# Build the 2026-12 partner synonym patch from inputs/partner-patch.tsv (the partners' reviewed file,
# column "Review Result" = MERGE / LINK / SKIP) plus the decisions Mark took on 2026-12-03:
#   1. a pair marked both MERGE and LINK  -> MERGE wins (the LINK row is dropped)
#   2. LINK rows joining two HP terms     -> skipped, listed in the report
#   3. two LINKs that would assert something false as CAUSES -> not applied, listed in the report
#   4. "consult HPO for missing links"    -> add Disease-CAUSES->Phenotype links for MONDO/HP pairs in the
#      SKG that MONDO cross-references (tier A) or whose labels match exactly (tier B), not already covered
#   5. CAUSES links supersede the earlier "no disease/phenotype links" rule
# Outputs (out/): merge SPARQL (run in Conductor), LINK N-Quads (load additively), REPORT.md.
# Reads Virtuoso read-only. Usage (from synonym-patch/): ruby build_partner_patch.rb
require 'net/http'
require 'json'
require 'set'
require 'fileutils'

EP = ENV['SPARQL_ENDPOINT'] || 'http://57.128.119.57:8890/sparql'
OBO = 'http://purl.obolibrary.org/obo/'
CUR = 'partner-manual-curation'
CUR_GRAPH = "urn:simpathic:#{CUR}"
OUT = File.join(__dir__, 'out')
FileUtils.mkdir_p(OUT)
DUBIOUS = {
  [OBO + 'MONDO_0009378', OBO + 'HP_0003348'] => 'hyper-beta-alaninemia vs Hyperalaninemia: beta-alanine and alanine are different metabolites, so "CAUSES" would be false',
  [OBO + 'MONDO_0012594', OBO + 'HP_0011900'] => 'complement factor I deficiency vs Hypofibrinogenemia: unrelated (complement factor I is not coagulation factor I, fibrinogen); the partners\' own review note says so'
}.freeze

def select(q)
  res = Net::HTTP.post_form(URI(EP), 'query' => q, 'format' => 'application/sparql-results+json')
  raise "SPARQL #{res.code}: #{res.body[0, 300]}" unless res.is_a?(Net::HTTPSuccess)
  JSON.parse(res.body)['results']['bindings'].map { |b| b.transform_values { |v| v['value'] } }
end
def esc(s) = s.to_s.gsub('\\', '\\\\\\\\').gsub('"', '\\"')
def short(u) = u.sub(OBO, '').sub(%r{https://pubchem.ncbi.nlm.nih.gov/}, 'pubchem:').sub('http://purl.uniprot.org/uniprot/', 'uniprot:')
def ns(u) = u.include?('/obo/HP_') ? 'HP' : u.include?('/obo/MONDO_') ? 'MONDO' : 'other'
PARTNER_GRAPH = 'FILTER(STRSTARTS(STR(?g), "urn:simpathic:context:") && ?g != <urn:simpathic:context:all_metadata>)'

# ---------- partner file ----------
rows = File.readlines(File.join(__dir__, 'inputs/partner-patch.tsv'), chomp: true).drop(1).each_with_index.map do |l, i|
  c = l.split("\t", -1)
  { line: i + 2, can: c[0], syn: c[1], type: c[2], names: c[3], note: c[4], result: c[6].strip }
end
merges = rows.select { |r| r[:result] == 'MERGE' }
merge_pairs = merges.map { |r| [r[:can], r[:syn]].sort }.to_set
canon = merges.to_h { |r| [r[:syn], r[:can]] } # synonym -> canonical
canon_of = ->(u) { canon[u] || u }
dropped_conflict, hp_hp, dubious, links = [], [], [], []
rows.select { |r| r[:result] == 'LINK' }.each do |r|
  if merge_pairs.include?([r[:can], r[:syn]].sort) then dropped_conflict << r
  elsif ns(r[:can]) == 'HP' && ns(r[:syn]) == 'HP' then hp_hp << r
  elsif (why = DUBIOUS[[r[:can], r[:syn]]]) then dubious << r.merge(why: why)
  else
    d, p = [r[:can], r[:syn]].partition { |u| ns(u) == 'MONDO' }.map(&:first)
    raise "LINK line #{r[:line]} is not MONDO+HP" unless d && p
    links << { disease: canon_of.(d), phenotype: p, origin: "partner file line #{r[:line]}", tier: 'partner' }
  end
end
skips = rows.select { |r| r[:result] == 'SKIP' }

# ---------- live labels (most frequent label per URI in partner graphs) ----------
def labels_for(uris)
  out = {}
  uris.uniq.each_slice(80) do |b|
    select(<<~Q).group_by { |x| x['u'] }.each { |u, xs| out[u] = xs.max_by { |x| x['n'].to_i }['l'] }
      SELECT ?u ?l (COUNT(*) AS ?n) WHERE { VALUES ?u { #{b.map { |u| "<#{u}>" }.join(' ')} }
        GRAPH ?g { ?u <http://www.w3.org/2000/01/rdf-schema#label> ?l } #{PARTNER_GRAPH} } GROUP BY ?u ?l
    Q
  end
  out
end

# ---------- "consult HPO": MONDO/HP pairs in the SKG missing from the partner file ----------
hp_nodes = select('SELECT DISTINCT ?u WHERE { GRAPH ?g { ?u a <https://w3id.org/biolink/vocab/Phenotype> } ' + PARTNER_GRAPH + ' }').map { |x| x['u'] }.to_set
mondo_nodes = select('SELECT DISTINCT ?u WHERE { GRAPH ?g { ?u a <https://w3id.org/biolink/vocab/Disease> } ' + PARTNER_GRAPH + ' }').map { |x| x['u'] }.to_set
xref = select(<<~Q)
  SELECT ?m ?x WHERE { GRAPH <urn:mondo:hierarchy> { ?m <http://www.geneontology.org/formats/oboInOwl#hasDbXref> ?x .
    FILTER(STRSTARTS(STR(?x), "HP:")) FILTER NOT EXISTS { ?m <http://www.w3.org/2002/07/owl#deprecated> true } } }
Q
norm = ->(s) { s.to_s.downcase.gsub(/[^a-z0-9 ]/, ' ').squeeze(' ').strip }
mondo_names = Hash.new { |h, k| h[k] = Set.new }
select(<<~Q).each { |x| mondo_names[norm.(x['s'])] << x['m'] if mondo_nodes.include?(x['m']) }
  SELECT ?m ?s WHERE { GRAPH <urn:mondo:hierarchy> { { ?m <http://www.w3.org/2000/01/rdf-schema#label> ?s } UNION
    { ?m <http://www.geneontology.org/formats/oboInOwl#hasExactSynonym> ?s } } FILTER(STRSTARTS(STR(?m), "#{OBO}MONDO_")) }
Q
hp_label = labels_for(hp_nodes.to_a)
cands = {}
xref.each do |x|
  h = "#{OBO}#{x['x'].sub('HP:', 'HP_')}"
  cands[[canon_of.(x['m']), h]] ||= 'A: MONDO cross-references this HP term' if mondo_nodes.include?(x['m']) && hp_nodes.include?(h)
end
hp_nodes.each do |h|
  mondo_names[norm.(hp_label[h])].each { |m| cands[[canon_of.(m), h]] ||= 'B: HP label = MONDO label or exact synonym' }
end
partner_pairs = links.map { |l| [l[:disease], l[:phenotype]] }.to_set
partner_hp = links.map { |l| l[:phenotype] }.to_set
# Only the rejected dubious pairs are excluded. (An HP term that appeared in a skipped HP-HP row is NOT
# excluded: that skip was about the HP-HP pair, not about the term's disease counterpart.)
added, not_added = [], []
cands.sort.each do |(m, h), why|
  next if partner_pairs.include?([m, h])
  if DUBIOUS.key?([m, h]) then not_added << { disease: m, phenotype: h, why: "#{why}; excluded (this pair was rejected as a false CAUSES)" }
  elsif partner_hp.include?(h) then not_added << { disease: m, phenotype: h, why: "#{why}; HP term already linked by the partners to #{links.select { |l| l[:phenotype] == h }.map { |l| short(l[:disease]) }.join(', ')}" }
  else added << { disease: m, phenotype: h, origin: why, tier: why[0] }
  end
end
all_links = links + added
dupes = all_links.group_by { |l| [l[:disease], l[:phenotype]] }.select { |_, v| v.size > 1 }
all_links = all_links.uniq { |l| [l[:disease], l[:phenotype]] }

# ---------- labels for every URI written ----------
lab = labels_for(all_links.flat_map { |l| [l[:disease], l[:phenotype]] } + not_added.flat_map { |l| [l[:disease], l[:phenotype]] } +
                 merges.map { |r| r[:can] } + merges.map { |r| r[:syn] })
missing_lab = (all_links.flat_map { |l| [l[:disease], l[:phenotype]] } + merges.map { |r| r[:can] }).uniq.reject { |u| lab[u] }
raise "no label in the SKG for: #{missing_lab.first(5)}" unless missing_lab.empty?

# ---------- LINK N-Quads ----------
nq = []
q = ->(s, p, o, g) { nq << "<#{s}> <#{p}> #{o.start_with?('"') ? o : "<#{o}>"} <#{g}> ." }
lit = ->(s) { "\"#{esc(s)}\"" }
RDFT = 'http://www.w3.org/1999/02/22-rdf-syntax-ns#type'
LAB = 'http://www.w3.org/2000/01/rdf-schema#label'
META = 'urn:simpathic:context:all_metadata'
all_links.each do |l|
  d, p = l[:disease], l[:phenotype]
  g = "urn:simpathic:context:pmc_#{short(d)}_#{short(p)}"
  q.(d, RDFT, 'https://bioportal.bioontology.org/ontologies/MONDO', g)
  q.(d, RDFT, 'https://w3id.org/biolink/vocab/Disease', g)
  q.(p, RDFT, 'http://edamontology.org/data_3275', g)
  q.(p, RDFT, 'https://w3id.org/biolink/vocab/Phenotype', g)
  q.(d, LAB, lit.(lab[d]), g)
  q.(p, LAB, lit.(lab[p]), g)
  q.('https://bioportal.bioontology.org/ontologies/MONDO', LAB, lit.('MONDO Term'), g)
  q.('https://w3id.org/biolink/vocab/Disease', LAB, lit.('Disease'), g)
  q.('http://edamontology.org/data_3275', LAB, lit.('HPO Ontology Term'), g)
  q.('https://w3id.org/biolink/vocab/Phenotype', LAB, lit.('Phenotype'), g)
  q.(d, 'urn:simpathic:associated-with', p, g)
  q.(p, 'urn:simpathic:associated-with', d, g)
  q.(g, 'urn:simpathic:skg-source', lit.(CUR), META)
  q.(g, 'urn:simpathic:source-relation', lit.('CAUSES'), META)
  q.(g, 'urn:simpathic:source-relation', lit.('ASSOCIATED_WITH'), META)
end
# merge records + provenance of the curation itself
DCT = 'http://purl.org/dc/terms/'
merges.each { |r| q.(r[:syn], "#{DCT}isReplacedBy", r[:can], CUR_GRAPH) }
q.(CUR_GRAPH, "#{DCT}title", lit.('SIMPATHIC SKG partner manual curation, 2026-12'), CUR_GRAPH)
q.(CUR_GRAPH, "#{DCT}created", '"2026-12-03"^^<http://www.w3.org/2001/XMLSchema#date>', CUR_GRAPH)
q.(CUR_GRAPH, "#{DCT}source", 'https://github.com/FAIR-Data-Systems/SIMPATHIC2/blob/b69e904/SKG_Mapping/synonym-patch/inputs/partner-patch.tsv', CUR_GRAPH)
q.(CUR_GRAPH, "#{DCT}description", lit.("Merges (dcterms:isReplacedBy: synonym -> canonical) applied to all partner graphs, and Disease-CAUSES->Phenotype links (context graphs urn:simpathic:context:pmc_*, skg-source \"#{CUR}\") agreed by the SIMPATHIC partners in their reviewed patch file, plus links added from MONDO's HP cross-references and exact label matches. See synonym-patch/out/REPORT.md."), CUR_GRAPH)
File.write(File.join(OUT, '2026-12_partner-manual-curation.nq'), nq.join("\n") + "\n")

# ---------- merge SPARQL ----------
vals3 = merges.map { |r| "    (<#{r[:syn]}> <#{r[:can]}> \"#{esc(lab[r[:can]])}\")" }.join("\n")
vals2 = merges.map { |r| "    (<#{r[:syn]}> <#{r[:can]}>)" }.join("\n")
File.write(File.join(OUT, '2026-12_partner-patch_merges.sparql'), <<~SPARQL)
  #  2026-12 partner synonym patch: MERGE (#{merges.size} synonym -> canonical pairs, partners' Review Result = MERGE).
  #  Rewrites every partner context graph (urn:simpathic:context:*, not all_metadata, not urn:mondo:hierarchy):
  #  op 1 moves triples whose SUBJECT is the synonym onto the canonical (the synonym's rdfs:label is replaced
  #  by the canonical's SKG label; original-id literals are kept, so provenance survives);
  #  op 2 does the same where the synonym is the OBJECT. Context graph names are identifiers and are kept.
  #  The merge records (synonym dcterms:isReplacedBy canonical) are in the LINK .nq file, graph <#{CUR_GRAPH}>.
  #  Run in Conductor as dba (or via /sparql-auth). Generated by build_partner_patch.rb.
  PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
  DELETE { GRAPH ?g { ?syn ?p ?o } }
  INSERT { GRAPH ?g { ?can ?p ?o2 } }
  WHERE {
    VALUES (?syn ?can ?clabel) {
  #{vals3}
    }
    GRAPH ?g { ?syn ?p ?o }
    #{PARTNER_GRAPH}
    BIND(IF(?p = rdfs:label, ?clabel, ?o) AS ?o2)
  } ;
  DELETE { GRAPH ?g { ?s ?p ?syn } }
  INSERT { GRAPH ?g { ?s ?p ?can } }
  WHERE {
    VALUES (?syn ?can) {
  #{vals2}
    }
    GRAPH ?g { ?s ?p ?syn }
    #{PARTNER_GRAPH}
  }
SPARQL

# ---------- report ----------
row = ->(r) { "| #{r[:line]} | #{short(r[:can])} | #{short(r[:syn])} | #{r[:names].to_s.gsub('|', ' / ')} |" }
pair = ->(l) { "| #{short(l[:disease])} #{lab[l[:disease]]} | #{short(l[:phenotype])} #{lab[l[:phenotype]] || hp_label[l[:phenotype]]} | #{l[:why] || l[:origin]} |" }
File.write(File.join(OUT, 'REPORT.md'), <<~MD)
  # SIMPATHIC SKG: partner synonym patch, 2026-12 (build report)

  Built #{Time.now.strftime('%Y-%m-%d')} from `inputs/partner-patch.tsv` (#{rows.size} rows: #{rows.map { |r| r[:result] }.tally.map { |k, v| "#{v} #{k}" }.join(', ')}).

  | Applied | Count |
  | --- | --- |
  | MERGE (synonym replaced by canonical in all partner graphs) | #{merges.size} |
  | LINK Disease-CAUSES->Phenotype from the partner file | #{links.size} |
  | LINK added from MONDO's HP cross-references / exact label matches ("consult HPO") | #{added.size} (tier A #{added.count { |a| a[:tier] == 'A' }}, tier B #{added.count { |a| a[:tier] == 'B' }}) |
  | **LINK graphs written** (`pmc_*`, skg-source "#{CUR}") | **#{all_links.size}** |

  ## Not applied, per the agreed rules

  ### LINK rows joining two HP terms (#{hp_hp.size}): skipped
  "Disease CAUSES Phenotype" does not fit two phenotypes; several are parent and child in HPO already.

  | Line | Term 1 | Term 2 | Names |
  | --- | --- | --- | --- |
  #{hp_hp.map(&row).join("\n")}

  ### LINK rows that would assert something false as CAUSES (#{dubious.size}): not applied

  | Line | Disease | Phenotype | Reason |
  | --- | --- | --- | --- |
  #{dubious.map { |r| "| #{r[:line]} | #{short(r[:can])} | #{short(r[:syn])} | #{r[:why]} |" }.join("\n")}

  ### Pairs marked both MERGE and LINK (#{dropped_conflict.size}): MERGE applied, LINK row dropped

  | LINK line | Term 1 | Term 2 | Names |
  | --- | --- | --- | --- |
  #{dropped_conflict.map(&row).join("\n")}

  ### SKIP rows (#{skips.size}): ignored as instructed

  | Line | Canonical | Synonym | Names |
  | --- | --- | --- | --- |
  #{skips.map(&row).join("\n")}

  ## Links added by "consulting HPO" (#{added.size})

  Pairs where both nodes are in the SKG and MONDO itself cross-references the HP term (tier A), or the HP label
  equals the MONDO label or a MONDO exact synonym (tier B), and the partners' file does not already cover the HP term.

  | Disease | Phenotype | Evidence |
  | --- | --- | --- |
  #{added.map(&pair).join("\n")}

  ### Candidates not added (#{not_added.size})

  | Disease | Phenotype | Why not |
  | --- | --- | --- |
  #{not_added.map(&pair).join("\n")}
MD

puts "MERGE: #{merges.size}; partner LINKs: #{links.size}; HP-HP skipped: #{hp_hp.size}; dubious: #{dubious.size}; conflict LINKs dropped: #{dropped_conflict.size}; SKIP: #{skips.size}"
puts "consult-HPO candidates: #{cands.size}; already in partner file: #{cands.keys.count { |k| partner_pairs.include?(k) }}; added: #{added.size} (A #{added.count { |a| a[:tier] == 'A' }}, B #{added.count { |a| a[:tier] == 'B' }}); not added: #{not_added.size}"
puts "duplicate link pairs collapsed: #{dupes.size}; LINK graphs: #{all_links.size}; N-Quads lines: #{nq.size}"
puts "wrote #{OUT}/{2026-12_partner-manual-curation.nq, 2026-12_partner-patch_merges.sparql, REPORT.md}"
