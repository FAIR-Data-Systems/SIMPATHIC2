# SKG_Mapping — Change Log and Run Instructions

This document covers all structural changes made to the mapping notebooks and map
files during the April–June 2026 label-consistency audit, together with complete
instructions for running the full pipeline from scratch.

---

## Background: What the pipeline does

Three partner SKGs (Radboud, Biovista, Demokritos) each contain edges between
biological entities (genes, diseases, phenotypes, drugs) expressed in
partner-specific vocabularies. This mapping pipeline:

1. **Translates** each partner's source identifiers into consolidated namespaces:
   - Disease → MONDO (`http://purl.obolibrary.org/obo/MONDO_*`)
   - Phenotype → HPO (`http://purl.obolibrary.org/obo/HP_*`)
   - Drug → PubChem CID (`https://pubchem.ncbi.nlm.nih.gov/compound/*`)
   - Gene/Protein → NCBI Entrez Gene URI + UniProt URI

2. **Assigns canonical `rdfs:label` values** for each consolidated entity from
   authoritative external databases (MONDO via OLS4, HPO via OLS4, PubChem
   `property/Title`, UniProt recommended protein name).

3. **Emits RDF N-Quads** (`.nq.large` files) via IRuby graphing notebooks, which
   are uploaded to Virtuoso (`http://57.128.119.57:8890/sparql`).

The sanity-check notebook `Label-Sanity-Check.ipynb` compares labels across all
three partners for a random sample of overlapping entities. All `✓` rows confirm
that when multiple partners reference the same CID/MONDO/HP/gene, their
`rdfs:label` is identical.

---

## Label policy (canonical source for each entity type)

| Entity type  | Canonical namespace   | Label source                                   |
|--------------|-----------------------|------------------------------------------------|
| Disease      | MONDO                 | OLS4 API (`api.ontology.org/v2/ontologies/mondo/terms/{id}`, field `label`) |
| Phenotype    | HPO                   | OLS4 API (`api.ontology.org/v2/ontologies/hp/terms/{id}`, field `label`) |
| Drug         | PubChem CID           | PubChem `property/Title` (= RecordTitle), with leading stereo prefix stripped (see §Gene/Drug notes) |
| Gene (NCBI)  | NCBI Entrez Gene URI  | UniProt recommended protein full name (`proteinDescription.recommendedName.fullName.value`) via UniProt REST API |
| Protein      | UniProt URI           | Same UniProt recommended protein full name     |

### Stereo prefix stripping for drugs

PubChem RecordTitle sometimes includes leading stereochemistry prefixes that are
not part of the conventional drug name (e.g. `L-Tryptophan`, `(S)-Ibuprofen`,
`(+/-)-Warfarin`). All three partner drug mapping notebooks apply:

```ruby
STEREO_PREFIX = /\A(?:(?:[LlDd]-)|(?:\([RrSsEeZz\+\-RS]\)-)|(?:\(\+\/\-\)-))+/
title.gsub(STEREO_PREFIX, '')
```

This is applied at map-generation time (not at graph-generation time). The map
files store the already-stripped label in their `IUPACname` column.

---

## Changes made — June 2026 label-consistency audit

### Problem discovered

A cross-partner sanity check (`Label-Sanity-Check.ipynb`) revealed that
`rdfs:label` on consolidated entities differed between partners for the same
identifier. Root causes:

- **Genes**: each partner was using a different naming source.
  Demokritos used NCBI mygene.info gene descriptions (e.g. "ataxin 3").
  Biovista used a mix of reviewed and unreviewed UniProt entries, and had
  multiple rows per gene when a gene had protein isoforms, causing non-canonical
  rows to be selected at graph time.
  The correct label for a gene is the **UniProt recommended protein full name**
  for its canonical Swiss-Prot accession (e.g. "Ataxin-3").

- **Drugs**: each partner used a different labelling database.
  Biovista used MeSH preferred labels.
  Demokritos used UMLS/BioPortal `prefLabel`.
  Radboud used PubChem `RecordTitle`.
  These databases disagree on stereochemistry ("L-Tryptophan" vs "Tryptophan"),
  class vs. specific compound ("Nitrogen Oxides" vs. "Nitric Oxide"), and
  occasionally on the conventional name entirely ("Epoprostenol" vs. "Prostacyclin").
  The fix was to standardise all three on PubChem `property/Title` for the CID,
  since PubChem is the authoritative database for the PubChem CID identifier.

---

### Demokritos — Gene labels

**File:** `demokritos/2026 Gene Mapping.ipynb`

**Cell `37dd511c`** (core mapping function `map_cui_to_geneinfo`) — **rewritten**:
- Added `get_uniprot_protein_name(accession)` function that calls
  `https://rest.uniprot.org/uniprotkb/{accession}?format=json` and extracts
  `proteinDescription.recommendedName.fullName.value`.
- `map_cui_to_geneinfo` now calls this for the Swiss-Prot accession returned by
  mygene.info, and uses the result as `recommended_full`. Falls back to
  mygene.info `name` if the UniProt call fails.
- Previously the code used `hit.dig('name')` from mygene.info, which returns
  NCBI gene descriptions (lower-case, unofficial, sometimes wrong).

**Cell `7a99c64b`** (patch cell, **already run**):
- Batch-fetches UniProt recommended names for all 2377 rows in
  `maps/2026-gene-mappings.map` using `https://rest.uniprot.org/uniprotkb/search`
  with batches of 50 accessions.
- Writes corrected `recommended_full` back to the map.
- **This patch is a one-time backfill.** Future runs of the mapping notebook will
  produce correct names directly without needing this cell.

---

### Biovista — Gene labels

**File:** `biovista/biovista-gene-2025.ipynb`

**Problem:** The SPARQL query against `https://sparql.uniprot.org/sparql/` was
fetching `?protein a up:Protein`, which includes both Swiss-Prot reviewed entries
and TrEMBL unreviewed entries. When a gene had multiple protein records, the
non-canonical TrEMBL isoform was sometimes returned first, giving wrong labels
(e.g. gene 4287 returned "ubiquitinyl hydrolase 1" instead of "Ataxin-3", gene
27010 returned "Thiamine pyrophosphokinase" instead of "Thiamine pyrophosphokinase 1").
Additionally, there were multiple rows per `bv_geneid` in the map when a gene had
multiple protein isoforms, causing the `find` selector in graphing notebooks to
pick whichever row appeared first.

**Cell `21e34242`** (SPARQL query) — **updated**:
- Changed `?protein a up:Protein` to `?protein a up:Reviewed_Protein`.
- This restricts results to Swiss-Prot reviewed entries only, excluding TrEMBL
  unreviewed sequences. Future map regenerations will only write reviewed entries.

**Cell `5dfc3ca5`** (SPARQL execution + write) — **updated**:
- Changed the batch result assertion from `abort "..." unless result.size >= 20`
  to `warn "Batch returned no results — some genes may lack a reviewed UniProt entry" if result.size == 0`.
- Rationale: after filtering to `up:Reviewed_Protein`, some gene batches may
  legitimately return fewer than 20 results, so aborting on size < 20 was wrong.

**Cell `2a62a6c3`** (protein name patch cell, **new, already run**):
- Batch-fetches UniProt recommended protein names for all accessions in
  `maps/2025-biovista-genes.map` using the UniProt search endpoint.
- Updates `recommended_full` column with the canonical protein name.

**Cell `13133d52`** (dedup cell, **new, already run**):
- Deduplicates the map to one row per `bv_geneid`, keeping the canonical
  Swiss-Prot O/P/Q-prefix accession.
- Canonical Swiss-Prot accessions match `/^[OPQ]\d[A-Z0-9]{3}\d$/` (6 chars,
  O/P/Q prefix). Other 6-char accessions rank second; 10-char TrEMBL accessions
  rank last.
- Map shrank from 958 rows to 575 rows.
- **This cell should be run once after every future map regeneration** to ensure
  only one row per gene reaches the graphing notebooks.

---

### Radboud — Drug labels

**File:** `radboud/map-drugs.ipynb`

**Cell `c90a517c`** (core functions) — **updated**:
- `get_more_metadata(cid)` was already using PubChem `pug_view/RecordTitle`.
- Updated the comment to state that all three partners now use PubChem
  RecordTitle as the canonical drug label source.
- `STEREO_PREFIX` regex defined here and applied in `get_more_metadata`.

**Cell `21703b72`** (patch cell, **new, already run**):
- Batch-fetches PubChem `property/Title` for all 1658 numeric CIDs in
  `maps/drugs.map` (100 CIDs per request, 17 batches).
- Applies `STEREO_PREFIX` strip and writes corrected `IUPACname` back to the
  map. 242 SUBSTANCE_* rows (biologics without numeric CIDs) are left unchanged.
- **This patch is a one-time backfill** of the existing map. Future runs of the
  main mapping cell `4c5082df` will call `get_more_metadata()` which already
  uses RecordTitle, so they will also produce correct labels directly.

---

### Biovista — Drug labels

**File:** `biovista/biovista-drug-2025.ipynb`

**Problem:** The main mapping loop was using the MeSH preferred label (`json['label']`
fetched from `https://id.nlm.nih.gov/mesh/{id}.json`) as `IUPACname`. MeSH
preferred labels often differ from PubChem RecordTitle: they may use class names
("Nitrogen Oxides" for a specific nitric oxide CID), omit stereochemistry
position indicators ("Fluorouracil" where PubChem says "5-Fluorouracil"), or
use alternative conventional names ("Epoprostenol" where PubChem says "Prostacyclin").

**New cell `e7510f73`** (inserted after markdown cell `3d2d33f5`) — **new**:
```ruby
STEREO_PREFIX = /\A(?:(?:[LlDd]-)|(?:\([RrSsEeZz\+\-RS]\)-)|(?:\(\+\/\-\)-))+/

def get_pubchem_title(cid)
  return nil unless cid.to_s =~ /^\d+$/
  url = "https://pubchem.ncbi.nlm.nih.gov/rest/pug/compound/cid/#{cid}/property/Title/JSON"
  resp = RestClient::Request.execute(method: :get, url: url, timeout: 15)
  return nil unless resp.code == 200
  JSON.parse(resp.body).dig('PropertyTable', 'Properties', 0, 'Title')
rescue
  nil
end
```

**Cell `b138146a-af37-41d3-9793-71b9dc00c642`** (main mapping loop) — **updated**:
- The `cids.each` block at the end of the loop now calls `get_pubchem_title(cid)`
  and stores the result (with stereo strip) as `iupac_label` for the `IUPACname`
  column.
- Falls back to the MeSH `name` only if the PubChem API call returns nil (network
  failure or CID not found).
- The now-unused `map_cid_to_iupacname(cid)` branch for `name == "UNKNOWN"` has
  been removed.

**Map file `maps/2025-biovista-drugs.map` — NOT YET UPDATED.**
The notebook must be re-run to regenerate this file with PubChem labels.

---

### Demokritos — Drug labels

**File:** `demokritos/2026 Drug Mapping.ipynb`

**Problem:** The main mapping loop used `hash[:name]` (= the BioPortal/UMLS
`prefLabel` from `map_umls_to_cid`) as `IUPACname`. BioPortal prefLabels come
from MeSH and SNOMED-CT and suffer the same class-vs-specific and naming
convention mismatches as described for Biovista above.

**New cell `a8945a1a`** (inserted after markdown cell `3d2d33f5`) — **new**:
Same `get_pubchem_title()` + `STEREO_PREFIX` helper as Biovista above.

**Cell `e4bfd527`** (main write loop) — **updated**:
- After `cid = hash[:cid]`, now calls `get_pubchem_title(cid)` and uses the
  result (with stereo strip) as `iupacname`.
- Falls back to `hash[:name]` (BioPortal prefLabel) if PubChem returns nil.

**Map file `maps/2026-drug-mappings.map` — NOT YET UPDATED.**
The notebook must be re-run to regenerate this file with PubChem labels.

---

## Current status of map files (as of June 2026)

| Partner    | Map file                              | IUPACname / recommended_full source  | Up to date? |
|------------|---------------------------------------|--------------------------------------|-------------|
| Radboud    | `radboud/maps/drugs.map`              | PubChem RecordTitle (patched)        | ✅          |
| Radboud    | `radboud/maps/genes.map`              | UniProt recommended name             | ✅          |
| Radboud    | `radboud/maps/diseases.map`           | MONDO label via OLS4                 | ✅          |
| Biovista   | `biovista/maps/2025-biovista-drugs.map`   | **MeSH label (stale)**          | ❌ Needs re-run |
| Biovista   | `biovista/maps/2025-biovista-genes.map`   | UniProt recommended name (patched)   | ✅          |
| Biovista   | `biovista/maps/2026-biovista-disease-mondo.map` | MONDO label via OLS4       | ✅          |
| Demokritos | `demokritos/maps/2026-drug-mappings.map`  | **BioPortal prefLabel (stale)** | ❌ Needs re-run |
| Demokritos | `demokritos/maps/2026-gene-mappings.map`  | UniProt recommended name (patched)   | ✅          |
| Demokritos | `demokritos/maps/2026-demokritos-disease-mondo.map` | MONDO label via OLS4 | ✅          |

## Open items from previous audit (see also `radboud/HANDOFF.md`)

The following were identified before the drug-label work and are still pending:

| Item | Status |
|------|--------|
| Biovista disease map — still ALL CAPS Biovista names, needs `get_mondo_label()` patch | ❌ Pending |
| Biovista `2026 BV Drug-Phenotype Graphing.ipynb` — uses raw Biovista ALL CAPS phenotype labels; needs OLS4 `get_hpo_label()` | ❌ Pending |
| Biovista `2026 BV Gene-Phenotype Graphing.ipynb` — same HPO label issue | ❌ Pending |
| Demokritos disease map — still UMLS source names, needs `get_mondo_label()` patch | ❌ Pending |

---

## From-scratch run instructions

Run the notebooks in the order below within each partner. All notebooks use the
**ruby3** kernel (IRuby). Each notebook must be run **top to bottom** (Kernel →
Restart & Run All, or cell by cell in order).

### API keys and environment

The Demokritos drug mapping notebook reads `ENV["APIKEY"]` for BioPortal. Set this
before starting the Jupyter server:
```bash
export APIKEY=<your-bioportal-api-key>
```

---

### 1. Radboud

#### 1a. Build maps

| Notebook | Output | Notes |
|----------|--------|-------|
| `radboud/map_diseases-mondo.ipynb` | `radboud/maps/diseases.map` | Slow (~several hours). Calls MONDO OLS4 for every disease. |
| `radboud/map-drugs.ipynb` | `radboud/maps/drugs.map` | Calls PubChem per ChEMBL ID. After main loop, run the biologics fallback cell (`5972d0ef`) for drugs that failed CID lookup. The patch cell (`21703b72`) is a one-time backfill and does NOT need to be re-run. |
| `radboud/map-genes.ipynb` | `radboud/maps/genes.map` | Calls Ensembl + UniProt. |

#### 1b. Run graphing notebooks

| Notebook | Output |
|----------|--------|
| `radboud/2026 Radboud Disease-Gene Graphing.ipynb` | `radboud/graph/2026_radboud_disease-gene.nq.large` |
| `radboud/2026 Radboud Drug-Disease Graphing.ipynb` | `radboud/graph/2026_drug-disease.nq.large` |
| `radboud/2026 Radboud Drug-Gene Graphing.ipynb` | `radboud/graph/2026_drug-gene.nq.large` |
| `radboud/2026 Radboud Drug-Phenotype Graphing.ipynb` | `radboud/graph/2026_drug-phenotype.nq.large` |
| `radboud/2026 Radboud Phenotype-Gene Graphing.ipynb` | `radboud/graph/2026_phenotype-gene.nq.large` |

---

### 2. Biovista

#### 2a. Build maps

| Notebook | Output | Notes |
|----------|--------|-------|
| `biovista/biovista-diseases-2026-Mondo.ipynb` | `biovista/maps/2026-biovista-disease-mondo.map` | Calls MONDO OLS4. |
| `biovista/biovista-drug-2025.ipynb` | `biovista/maps/2025-biovista-drugs.map` | Calls MeSH for CID lookup, then PubChem `property/Title` for each CID. Slow (~477 drugs × 3 API calls + per-CID title fetch). |
| `biovista/biovista-gene-2025.ipynb` | `biovista/maps/2025-biovista-genes.map` | Calls UniProt SPARQL endpoint for reviewed proteins. **After the main SPARQL loop completes, also run the dedup cell (`13133d52`)** to collapse to one row per gene. The protein name patch cell (`2a62a6c3`) does NOT need to be re-run (its logic is now built into the core). |
| `biovista/biovista-phenotypes.ipynb` | `biovista/maps/2025-biovista-phenotypes.map` | — |
| `biovista/biovista-pathways-2025.ipynb` | `biovista/maps/2025-biovista-pathways.map` | — |

#### 2b. Run graphing notebooks

| Notebook | Output |
|----------|--------|
| `biovista/2026 BV Disease-Gene Graphing.ipynb` | `biovista/graph/2026_disease-gene.nq.large` |
| `biovista/BV Drug-Disease Graphing.ipynb` | `biovista/graph/2026_biovista_drug-disease.nq.large` |
| `biovista/BV Drug-Gene Graphing.ipynb` | `biovista/graph/2026_biovista_drug-gene.nq.large` |
| `biovista/2026 BV Drug-Phenotype Graphing.ipynb` | `biovista/graph/2026_drug-phenotype.nq.large` |
| `biovista/2026 BV Gene-Phenotype Graphing.ipynb` | *(no `.nq.large` found — check output path)* |

> **Note:** `2026 BV Drug-Phenotype Graphing.ipynb` and `2026 BV Gene-Phenotype Graphing.ipynb`
> still use raw Biovista ALL CAPS phenotype labels (`hpo_label = RDF::Literal.new(pheno_label)`).
> These need an OLS4 `get_hpo_label()` fix before the next upload (see `radboud/HANDOFF.md` §Step 6).
> Run them anyway to produce current graph files, but flag for fix before uploading.

---

### 3. Demokritos

#### 3a. Build maps

| Notebook | Output | Notes |
|----------|--------|-------|
| `demokritos/2026-Disease Mapping.ipynb` | `demokritos/maps/2026-demokritos-disease-mondo.map` | Calls MONDO OLS4. |
| `demokritos/2026 Drug Mapping.ipynb` | `demokritos/maps/2026-drug-mappings.map` | Calls BioPortal for CUI→prefLabel→CID, then PubChem `property/Title` for each CID. Requires `APIKEY` env var. ~1213 CUIs, multiple API calls each. Allow several hours. |
| `demokritos/2026 Gene Mapping.ipynb` | `demokritos/maps/2026-gene-mappings.map` | Calls mygene.info then UniProt REST per gene. The patch cell (`7a99c64b`) does NOT need to be re-run. |
| `demokritos/2026 Phenotype Mapping.ipynb` | *(check output)* | — |

#### 3b. Run graphing notebooks

| Notebook | Output |
|----------|--------|
| `demokritos/2026 Disease-Gene Graphing.ipynb` | `demokritos/graph/2026-disease-gene.nq.large` |
| `demokritos/2026 Drug-Disease Graphing.ipynb` | `demokritos/graph/2026-demokritos_drug-disease.nq.large` |
| `demokritos/2026 Drug-Gene Graphing.ipynb` | `demokritos/graph/2026-demokritos_drug-gene.nq.large` |
| `demokritos/2026 Drug-Phenotype Graphing.ipynb` | `demokritos/graph/2026-drug-phenotype.nq.large` |
| `demokritos/2026 Gene-Phenotype Graphing.ipynb` | `demokritos/graph/2026-gene-phenotype.nq.large` |
| `demokritos/2026 Phenotype-Disease Graphing.ipynb` | `demokritos/graph/2026-phenotype-disease.nq.large` |
| `demokritos/2026 Phenotype-Drug Graphing.ipynb` | `demokritos/graph/2026-phenotype-drug.nq.large` |
| `demokritos/2026 Phenotype-Gene Graphing.ipynb` | `demokritos/graph/2026-phenotype-gene.nq.large` |

---

### 4. Sanity check (run between mapping and uploading)

Open `Label-Sanity-Check.ipynb`. Run each cell in order. Every entity type
should show ≥ 90% `✓` matches. Investigate any `✗` before uploading. The check
compares all partners that share a given identifier and flags cases where the
label differs.

---

### 5. Upload to Virtuoso

Before uploading any partner's graphs, delete the existing `rdfs:label` triples
for that partner from Virtuoso (to avoid duplicate labels). The SPARQL UPDATE
pattern is:

```sparql
DELETE {
  GRAPH ?g { ?s <http://www.w3.org/2000/01/rdf-schema#label> ?label }
}
WHERE {
  GRAPH ?g {
    ?s <http://www.w3.org/2000/01/rdf-schema#label> ?label .
    ?g <http://simpathic.eu/skg-source> "Radboud"   # change per partner
  }
}
```

Post via: `curl -X POST http://57.128.119.57:8890/sparql -d 'query=...'`

Then upload the `.nq.large` files normally; non-label triples already in
Virtuoso will be deduplicated automatically.

---

## Notes on specific naming surprises

- **Fluorouracil vs 5-Fluorouracil**: PubChem RecordTitle for CID 3385 is
  "5-Fluorouracil" (the position indicator is part of the IUPAC-preferred name).
  MeSH and UMLS use "Fluorouracil" as a shorthand. After all three notebooks are
  re-run, all three partners will output "5-Fluorouracil". This is correct.

- **Prostacyclin vs Epoprostenol**: PubChem uses "Prostacyclin" as the RecordTitle.
  MeSH uses "Epoprostenol" (the INN). Both refer to PGI2. After re-run, all three
  partners will use "Prostacyclin".

- **Glimepiride**: PubChem CID 3476 RecordTitle is a systematic CAS-style name, not
  the INN "Glimepiride". This is a quirk of PubChem's nomenclature for this
  compound. All three partners will agree on the same long name after re-run.
  This can be fixed in a future pass by looking up the INN separately, but
  consistency across partners is the primary goal.

- **The prion protein (gene 4267 / PRNP)**: mygene.info returns the Swiss-Prot
  accession as an Array `["P04156"]` rather than a string. The Demokritos gene
  mapping core function handles this with `protein = protein.first if protein.is_a?(Array)`.

---

## Changes made — 2026-06-23/24 (database purge + URI collision fix + ML dataset)

### Database purged

The Virtuoso triple store was fully wiped using the Conductor's SPARQL editor
(logged in as `dba`) with two queries:

```sparql
-- 1. Delete all SKG data graphs
DELETE { GRAPH ?g { ?s ?p ?o } }
WHERE {
  GRAPH ?g { ?s ?p ?o }
  FILTER(CONTAINS(STR(?g), "simpathic"))
  FILTER(?g != <urn:simpathic:context:all_metadata>)
}

-- 2. Clear the metadata graph
CLEAR GRAPH <urn:simpathic:context:all_metadata>
```

The `CLEAR GRAPH` was used for step 2 because `DELETE WHERE` on the metadata
graph (~2 million entries) hit Virtuoso's internal hash dictionary limit.
`CLEAR GRAPH` is only available to `dba` via the Conductor; normal user accounts
must use `DELETE { GRAPH ... } WHERE { ... }`.

**All partner data must be reloaded** by re-running the graphing notebooks (see
run instructions above).

---

### CRITICAL: Named graph URI collision — fixed in all graphing notebooks

**Problem:** Context/graph URIs were built from entity IDs only:
`urn:simpathic:context:<id1>_<id2>`. Because Biovista and Demokritos both use
PubChem CIDs for drugs and MONDO URIs for diseases, they could produce identical
context URIs for unrelated observations. Deleting one partner's graphs via
`skg-source` would destroy data from another partner if any context graph was
shared.

**Fix:** All active graphing notebooks now embed a provider prefix in the context
URI immediately after `urn:simpathic:context:`:

| Partner | Old pattern | New pattern |
|---|---|---|
| Biovista | `urn:simpathic:context:#{id1}_#{id2}` | `urn:simpathic:context:bv_#{id1}_#{id2}` |
| Demokritos | `urn:simpathic:context:#{id1}_#{id2}` | `urn:simpathic:context:dem_#{id1}_#{id2}` |
| Radboud | `urn:simpathic:context:#{id1}_#{id2}` | `urn:simpathic:context:rad_#{id1}_#{id2}` |

Note: the Biovista Gene-Phenotype notebook already used `bv_` (introduced
earlier) and was left unchanged.

**19 notebooks changed** (active notebooks only; `deprecated/` and `DEP/`
subfolders not touched):
- `biovista/2026 BV Disease-Gene Graphing.ipynb`
- `biovista/2026 BV Disease-Phenotype Graphing.ipynb`
- `biovista/2026 BV Drug-Phenotype Graphing.ipynb`
- `biovista/BV Drug-Disease Graphing.ipynb`
- `biovista/BV Drug-Gene Graphing.ipynb`
- `demokritos/2026 Disease-Gene Graphing.ipynb`
- `demokritos/2026 Disease-Phenotype Graphing.ipynb`
- `demokritos/2026 Drug-Disease Graphing.ipynb`
- `demokritos/2026 Drug-Gene Graphing.ipynb`
- `demokritos/2026 Drug-Phenotype Graphing.ipynb`
- `demokritos/2026 Gene-Phenotype Graphing.ipynb`
- `demokritos/2026 Phenotype-Disease Graphing.ipynb`
- `demokritos/2026 Phenotype-Drug Graphing.ipynb`
- `demokritos/2026 Phenotype-Gene Graphing.ipynb`
- `radboud/2026 Radboud Disease-Gene Graphing.ipynb`
- `radboud/2026 Radboud Drug-Disease Graphing.ipynb`
- `radboud/2026 Radboud Drug-Gene Graphing.ipynb`
- `radboud/2026 Radboud Drug-Phenotype Graphing.ipynb`
- `radboud/2026 Radboud Phenotype-Gene Graphing.ipynb`

---

### Deletion utility scripts — fixed

**`Utilities/Patches/delete_using_http.rb`** (delete graphs for one `skg-source`):
- Added exponential-backoff retry on 503 (up to 5 retries, starting at 10 s).
- Changed behaviour on failure from `abort` to log-and-continue; failures are
  summarised at the end and script exits with code 1.
- Replaced `DROP SILENT GRAPH <g>` with
  `DELETE { GRAPH <g> { ?s ?p ?o } } WHERE { GRAPH <g> { ?s ?p ?o } }` because
  the SPARQL user account has write-triple privilege but not DROP privilege.
- Fixed `WITH <simp:context:all_metadata>` (literal prefix URI) to
  `WITH <urn:simpathic:context:all_metadata>` (fully expanded URI).
- Added a final verification SELECT to confirm zero graphs remain after the run.

**`Utilities/Patches/purge_all_graphs.rb`** (full purge, keep ontology graphs):
- Changed `CLEAR GRAPH <g>` to `DELETE { GRAPH <g> { ?s ?p ?o } } WHERE { ... }`
  for the same permission reason as above.
- Changed `CLEAR GRAPH <annotation_graph>` to
  `WITH <annotation_graph> DELETE { ?s ?p ?o } WHERE { ?s ?p ?o }`.
- Added same exponential-backoff retry logic on 503/network errors.
- Excluded `all_metadata` from the data-graph discovery query to avoid
  attempting to clear it twice.
- Kept existing 16-thread parallel architecture.

---

### ML dataset — canonical disease URI mapping added

**Problem identified via data analysis:** Partners operate at different levels of
MONDO granularity. Radboud uses disease subtypes (e.g. MONDO_0017174
"MJD type 1") while Biovista uses the parent disease (MONDO_0007182
"Machado-Joseph disease"). These were treated as different entities during
merging, suppressing cross-partner overlap.

**Analysis findings:**
- Biovista covers exactly 10 diseases (the target diseases).
- Demokritos covers 1,651 diseases — its source knowledge graph is broader.
  Only 7 of Biovista's 10 target diseases appear as exact matches in Demokritos;
  the remaining 3 appear as subclass matches. All Demokritos data is kept.
- All three partners use the same URI schemes (UniProt, PubChem, OBO), so there
  is no identifier mismatch.
- Prior cross-partner overlap was only 553 unique pairs (out of 538 K total).

**Fix — three new/modified scripts in `Utilities/Queries/`:**

`generate_canonical_lookup.rb` *(new)*:
- Queries the MONDO hierarchy graph (`urn:mondo:hierarchy`) using
  `rdfs:subClassOf+` to find all descendants of the 10 target diseases.
- Outputs `canonical_disease.tsv` (two columns: `specific_uri`, `canonical_uri`).
- Diseases not in any target disease's subtree are not written; consuming
  scripts default to identity for those.
- Run once after reloading MONDO, before running `build_ml_set.rb`.

`build_ml_set.rb` *(modified)*:
- Loads `canonical_disease.tsv` at startup.
- Adds two new output columns: `canonical_entity1_uri` and `canonical_entity2_uri`.
- For Disease entities: canonical = lookup result; for all others: canonical = exact URI.
- SPARQL endpoint now reads `ENV['SPARQL_ENDPOINT']` with fallback to
  `http://localhost:8890/sparql` (SSH tunnel default).

`merge_evidence.rb` *(modified)*:
- Groups on `[canonical_entity1_uri, entity1_type, canonical_entity2_uri, entity2_type]`
  instead of exact URIs, so subclass diseases fold into their parent target disease.
- Adds `entity1_uri` and `entity2_uri` output columns listing all specific URIs
  that were folded into each canonical pair (pipe-separated, for traceability).
- Backward-compatible: falls back to exact URIs if the input lacks canonical columns.

**Output columns of `merged_evidence.csv.large` are now:**
```
canonical_entity1_uri  entity1_name  entity1_type
canonical_entity2_uri  entity2_name  entity2_type
rels  sources  evidence
entity1_uri  entity2_uri
```

---

## Changes made — 2026-06-26 (Biovista drug map CID correction)

### Root cause of Trolox/2-Bromopyridine mismatch — systemic PubChem bug

**Trigger:** Partner email thread flagged "2-Bromopyridine" appearing as a drug
for Trolox-related phenotypes. Investigation confirmed the mapping error was in
`biovista/maps/2026-biovista-drugs.map`: entry C010643 (6-hydroxy-2,5,7,8-
tetramethylchroman-2-carboxylic acid / Trolox) was mapped to PubChem CID 2724044
("2-Bromopyridine 1-oxide hydrochloride") instead of CID 40634 (Trolox).

**Root cause:** PubChem's `xref/RegistryID` cross-reference database contains
incorrect entries for many MeSH C-prefix Supplementary Chemical Records (SCRs).
C-prefix entries are "supplementary" MeSH concepts not in the main MeSH hierarchy.
When the pipeline queries `https://pubchem.ncbi.nlm.nih.gov/rest/pug/compound/
xref/RegistryID/{C_ID}/cids/JSON`, PubChem returns a CID for a wrong compound for
a significant fraction of C-prefix entries. All affected C-prefix entries also had
no CAS registry number in MeSH (`registryNumber: null`), so the CAS-based fallback
(method 2) was skipped. The name-search fallback (method 3) was never reached
because method 1 returned a (wrong) result.

**Scope:** 21 of 93 C-prefix entries in the drug map had wrong CIDs due to this
bug. A further 18 were flagged as suspicious but were confirmed correct (synonyms
and abbreviations). 2 entries (digoxin Fab fragments, calpain inhibitors) were
proteins/classes that should not be in the drug map.

**Fixes:**

`biovista/maps/2026-biovista-drugs.map` — **corrected in place** (backup at
`2026-biovista-drugs.map.bak`):
- 21 CIDs corrected by re-querying PubChem by name (method 3 of pipeline).
- 2 non-small-molecule entries removed (digoxin Fab fragments, calpain inhibitors).
- 4 duplicate rows collapsed (entries where multiple wrong CIDs now both resolve
  to the same correct CID after name search).
- Net row count: 417 → 408.

Corrected entries include (old CID → new CID):
| MeSH ID | Compound | Old CID | New CID |
|---------|----------|---------|---------|
| C010643 | Trolox | 2724044 | 40634 |
| C031149 | glycolic acid | 18210 | 757 |
| C024989 | coenzyme Q10 | 248961 | 5281915 |
| C003223 | propionylcarnitine | 7376 | 107738 |
| C054207 | etomoxir | 11094883 | 9840324 |
| C020549 | zomepirac | 608487 | 5733 |
| C004742 | daidzein | 67325 | 5281708 |
| C008088 | alfacalcidol | 97794 | 5282181 |
| C031385 | anthranilic acid | 46942323 | 227 |
| C059659 | technetium Tc 99m bicisate | 12807830 | 155491161 |
| C016030 | pantogab | 10888467 | 2527 |
| C009265 | carbidopa-levodopa | 268563 | 104778 |
| C033668 | calpastatin | 88324 | 90488788 |
| C045651 | epigallocatechin gallate | 2737204 | 65064 |
| C038131 | epalrestat | 465065 | 1549120 |
| C030614 | picolinic acid | 21026 | 1018 |
| C033110 | RV 538 | 4715030 | 114736 |
| C031349 | 7-OH-DPAT | 53234195 | 1219 |
| C032727 | piperidine | 21073920 | 8082 |

`biovista/biovista-drug-2026.ipynb` — **cell 11 patched**:
- The `xref/RegistryID` lookup (method 1) is now skipped for C-prefix MeSH entries.
  The pipeline falls directly to CAS lookup (method 2) then name search (method 3).
- This prevents the PubChem cross-reference bug from silently producing wrong CIDs
  in future map regenerations.

**Impact on existing graph data:** The Biovista drug graphing notebooks will need
to be re-run after the database is reloaded (see step 1 of the ML dataset
regeneration workflow). The corrected map is already in place.

---

### Biovista — "Compound" type entities silently dropped

**Trigger:** Partner email flagged missing drugs: Doconexent, Trehalose, Lactose,
Vatiquinone. Investigation showed all four are present in the raw Biovista KG
(`bv-kg-20260617.large`) but absent from the drug map and all graph outputs.

**Root cause:** Biovista's raw KG uses `type == "Compound"` for 5 entries
(Trehalose D014199, Lactose D007785, Docosahexaenoic Acids D004281,
alpha-tocotrienol quinone / Vatiquinone C571746, diosmetin C039602) instead of
`type == "Drug"`. The mapping notebook (cell 7) and all three drug graphing
notebooks filtered exclusively on `type == "Drug"`, so these entries were
silently skipped — no entries in the errors file because the filter runs before
any error-logging code.

The 5 entries account for 1,958 rows in the raw KG (1,257 Compound→Gene,
689 Compound→Phenotype, 12 Disease→Compound).

**Fix — 4 notebooks patched:**

`biovista/biovista-drug-2026.ipynb` — cell 7: changed `row["type_X"] == "Drug"`
to `["Drug", "Compound"].include?(row["type_X"])` so these entries now enter
`meshdrugs` and are processed through the MeSH→CID lookup.

`biovista/BV Drug-Disease Graphing.ipynb` — same filter fix in the main loop.

`biovista/BV Drug-Gene Graphing.ipynb` — same filter fix in the main loop.

`biovista/2026 BV Drug-Phenotype Graphing.ipynb` — same filter fix in the main loop.

**Next step:** Re-run `biovista-drug-2026.ipynb` to regenerate the drug map
(the 5 Compound entries will now be looked up and added). Then re-run the three
drug graphing notebooks to produce graph files that include these drugs.

---

## Changes made — 2026-06-29/30 (source-relation fixes, Virtuoso corruption, full reload)

### Missing `simp:source-relation` in five graphing notebooks

**Problem discovered:** `build_ml_set.rb` SPARQL requires `?graph simp:source-relation ?rel`
as a **non-optional** triple. Any named graph missing this predicate in `all_metadata` is
silently excluded from the ML dump. Symptom: uploading Biovista drug-gene data (80,409
named graphs in Virtuoso) added zero rows to the Drug→Gene output.

**Root cause:** Five active graphing notebooks wrote `skg-source`, `evidence`, and `score`
to `all_metadata` but omitted `source-relation`:

| Notebook | Added value |
|---|---|
| `biovista/BV Drug-Gene Graphing.ipynb` | `ASSOCIATED_WITH` |
| `biovista/BV Drug-Disease Graphing.ipynb` | `ASSOCIATED_WITH` |
| `radboud/2026 Radboud Disease-Gene Graphing.ipynb` | `IS_ASSOCIATED_WITH` |
| `radboud/2026 Radboud Drug-Disease Graphing.ipynb` | `TREAT` |
| `radboud/2026 Radboud Drug-Gene Graphing.ipynb` | `TARGET` |

All five notebooks were patched to add:
```ruby
graph << RDF::Statement.new(context_uri, SIMPATHIC['source-relation'],
                            RDF::Literal.new("..."), graph_name: general_context)
```

**Canonical `simp:source-relation` values by partner and type:**

| Partner    | Notebook type      | Value |
|------------|--------------------|-------|
| Radboud    | Drug-Disease       | `TREAT` |
| Radboud    | Drug-Gene          | `TARGET` |
| Radboud    | Disease-Gene       | `IS_ASSOCIATED_WITH` |
| Radboud    | Drug-Phenotype     | `TREAT` |
| Radboud    | Phenotype-Gene     | `IS_ASSOCIATED_WITH` |
| Biovista   | All notebooks      | `ASSOCIATED_WITH` |
| Demokritos | All notebooks      | varies (pulled from raw data) |

**Impact on ML dump row counts (split_evidence file):**

| Run | Total rows | Drug→Gene | Drug→Disease |
|-----|-----------|-----------|-------------|
| Before fix (BV drug graphs deleted) | 414,822 | 447 | 362 |
| After BV drug-phenotype re-upload only | 588,200 | 447 | 362 |
| After all fixes + full reload | 1,104,284 | 88,555 | 1,125 |

---

### `TREAT_EXPANSIVE` — added experimentally, then removed

A second `simp:source-relation` triple with value `"TREAT_EXPANSIVE"` had been added
to `radboud/2026 Radboud Drug-Phenotype Graphing.ipynb` alongside `"TREAT"` as an
experiment in relation harmonisation across partners (Demokritos uses DISRUPTS,
IS_TREATED, PREVENTS etc. for drug-disease; Radboud uses TREAT).

**Decision:** `TREAT_EXPANSIVE` was abandoned. The specific Demokritos relation values
carry meaningful semantic information and should be preserved. Harmonisation for ML
purposes should be done in post-processing (e.g. a `relation_category` column in
`merge_evidence.rb`), not by flattening the graph.

**Fix:** Line removed from `2026 Radboud Drug-Phenotype Graphing.ipynb`. 336 triples
deleted from Virtuoso via:
```sparql
WITH <urn:simpathic:context:all_metadata>
DELETE { ?g <urn:simpathic:source-relation> "TREAT_EXPANSIVE" }
WHERE  { ?g <urn:simpathic:source-relation> "TREAT_EXPANSIVE" }
```

---

### Virtuoso data corruption — stale CIDs from pre-correction uploads

**Problem:** After running `delete_bv_drug_graphs.rb` and re-uploading corrected
drug graphs, the wrong CID 2724044 (2-Bromopyridine) was still appearing in the
ML dump with the same count (~1,244 rows) as the correct CID 40634 (Trolox).

**Root cause:** Named graphs had been loaded twice — once before the map correction
(with CID 2724044) and once after (with CID 40634). Virtuoso's N-Quads loader
**appends** to existing named graphs rather than replacing them. Both CIDs coexisted
in the same `urn:simpathic:context:bv_C010643_*` named graphs. Because the original
bug was systemic (affecting ~22% of C-prefix entries), selective correction was not
reliable — the same double-load likely affected other corrected CIDs.

**Fix:** Full Virtuoso purge (June 30) followed by clean reload from on-disk
`.nq.large` files. All 20 on-disk graph files were verified clean (no CID 2724044
or other pre-correction CIDs) before upload.

**Lesson:** Always run `delete_bv_drug_graphs.rb` (or a full purge) **before**
re-uploading corrected graph files. Never rely on a second upload to overwrite
incorrect data in Virtuoso — it will append instead.

---

### Verified graph file inventory (all files confirmed correct before June 30 reload)

| File | Size | source-relation triples |
|---|---|---|
| `biovista/graph/2026_biovista_drug-disease.nq.large` | 2.1 MB | 746 |
| `biovista/graph/2026_biovista_drug-gene.nq.large` | 358 MB | 86,584 |
| `biovista/graph/2026_biovista_gene-phenotype.nq.large` | 379 MB | 90,663 |
| `biovista/graph/2026_disease-gene.nq.large` | 2.9 MB | 684 |
| `biovista/graph/2026_disease-phenotype.nq.large` | 2.6 MB | 985 |
| `biovista/graph/2026_drug-phenotype.nq.large` | 245 MB | 84,946 |
| `demokritos/graph/2026-demokritos_drug-disease.nq.large` | 1.8 MB | 826 |
| `demokritos/graph/2026-demokritos_drug-gene.nq.large` | 2.6 MB | 741 |
| `demokritos/graph/2026-disease-gene.nq.large` | 28 MB | 7,983 |
| `demokritos/graph/2026-disease-phenotype.nq.large` | 237 KB | 89 |
| `demokritos/graph/2026-drug-phenotype.nq.large` | 261 KB | 100 |
| `demokritos/graph/2026-gene-phenotype.nq.large` | 2.0 MB | 474 |
| `demokritos/graph/2026-phenotype-disease.nq.large` | 554 KB | 210 |
| `demokritos/graph/2026-phenotype-drug.nq.large` | 202 KB | 77 |
| `demokritos/graph/2026-phenotype-gene.nq.large` | **0 bytes** | — (expected: raw data has 2 unmappable rows) |
| `radboud/graph/2026_drug-disease.nq.large` | 184 KB | 73 |
| `radboud/graph/2026_drug-gene.nq.large` | 13 MB | 3,153 |
| `radboud/graph/2026_drug-phenotype.nq.large` | 881 KB | 674 |
| `radboud/graph/2026_phenotype-gene.nq.large` | 16.5 MB | 4,045 |
| `radboud/graph/2026_radboud_disease-gene.nq.large` | 167 MB | 40,864 |

---

### Partner bug report — resolution status (as of 2026-06-30)

Email thread from Fotis/Vassilis (June 24–25) raised the following items:

| Item | Status |
|---|---|
| 2-Bromopyridine appearing for Trolox phenotypes | ✅ Fixed — C010643 corrected to CID 40634 |
| Doconexent missing from graph | ✅ Fixed — Compound type filter added |
| Vatiquinone missing from graph | ✅ Fixed — Compound type filter added |
| Trehalose missing from graph | ✅ Fixed — Compound type filter added |
| Lactose missing from graph | ✅ Fixed — Compound type filter added |
| Sonlicromanol (CID 72710875) | ⚠ Not in Biovista drug map — MeSH entry not mapping to this CID via any lookup method |
| Talarozole — no links | ✅ Confirmed data issue in Biovista (no literature evidence), not a mapping bug |
| Gelatin | ✅ Agreed by Vassilis to skip |

---

## Changes made — 2026-06-30 (post-reload patches to Virtuoso and CSV dumps)

### TREAT_EXPANSIVE reintroduced by the full reload — fixed again

After the June 30 full purge and reload, `TREAT_EXPANSIVE` reappeared in Virtuoso
because the on-disk file `radboud/graph/2026_drug-phenotype.nq.large` was generated
on June 23 — before the notebook fix on June 29 — and still contained 337
`TREAT_EXPANSIVE` source-relation triples alongside 337 `TREAT` triples. When this
file was reloaded into the clean Virtuoso instance, TREAT_EXPANSIVE was reintroduced
as 336 triples in `all_metadata` (674 rows in the ML dump, both directions).

**Fix — two steps:**

1. SPARQL DELETE via `Utilities/Patches/fix_treat_expansive_and_hpo_label.rb`:
   ```sparql
   WITH <urn:simpathic:context:all_metadata>
   DELETE { ?g simp:source-relation "TREAT_EXPANSIVE" }
   WHERE  { ?g simp:source-relation "TREAT_EXPANSIVE" }
   ```
   Verified: 336 → 0 TREAT_EXPANSIVE triples in Virtuoso.

2. In-place CSV patch via `Utilities/Patches/patch_csv_dumps.py`:
   - `"TREAT | TREAT_EXPANSIVE"` → `"TREAT"` in `rels` column (674 rows in split, 652 in merged).

**Note:** The on-disk file `radboud/graph/2026_drug-phenotype.nq.large` (dated June 23)
still contains TREAT_EXPANSIVE. It should be regenerated by re-running
`2026 Radboud Drug-Phenotype Graphing.ipynb` when convenient. Until then, do NOT
reload this file into Virtuoso without first patching or replacing it.

---

### HP_0002140 bad label — fixed in Virtuoso and CSV

One Radboud phenotype-gene named graph (`urn:simpathic:context:rad_HP_0002140_ENSG00000068024`)
stored the OLS4 error string `"no HPO match found for HP_0002140"` as the `rdfs:label`
for HP_0002140 (Ischemic stroke), the result of a transient OLS4 API failure during
the June 23 notebook run. HP_0002140 appears only once in Radboud's Phenotype-Gene
data (paired with ENSG00000068024 / MAPT), so only this one graph was affected.
Four ML dump rows carried the bad label.

**Fix** (same script `fix_treat_expansive_and_hpo_label.rb`):
```sparql
DELETE { GRAPH <urn:simpathic:context:rad_HP_0002140_ENSG00000068024>
         { <http://purl.obolibrary.org/obo/HP_0002140> rdfs:label "no HPO match found for HP_0002140" } }
WHERE  { ... }

INSERT { GRAPH <urn:simpathic:context:rad_HP_0002140_ENSG00000068024>
         { <http://purl.obolibrary.org/obo/HP_0002140> rdfs:label "Ischemic stroke" } }
WHERE  { SELECT * WHERE { } LIMIT 1 }
```

Also patched in both CSV dumps via `patch_csv_dumps.py` (4 rows in each file).

---

### CSV dumps patched in-place; TSV format validated

Rather than re-running `build_ml_set.rb` (~1 hour), both ML dump files were patched
directly by `Utilities/Patches/patch_csv_dumps.py`. All replacements are exact-string
matches on the `rels` and `entity_name` columns; no regex or partial matches.

Post-patch TSV validation confirmed:
- `JUNE_all_pairs_both_orientations_split_evidence.csv.large`: 11 columns, 1,107,422 data rows, 0 column-count errors
- `JUNE_all_pairs_both_orientations_merged_evidence.csv.large`: 11 columns, 1,042,001 data rows, 0 column-count errors

No TREAT_EXPANSIVE or bad HPO labels remain in either file.

---

### SUBSTANCE_135346864 — label inconsistency identified (pending partner decision)

Drug URI `https://pubchem.ncbi.nlm.nih.gov/substance/135346864` has inconsistent
`rdfs:label` values across partners:

| Partner | Source ID | Label | Biological entity |
|---------|-----------|-------|-------------------|
| Radboud | CHEMBL1201476 | "Clexane" | enoxaparin (LMWH brand) |
| Radboud | CHEMBL2107886 | "Clivarine" | reviparin (LMWH brand) |
| Biovista | MeSH D006493 | "Heparin" | heparin (generic class) |

All three source IDs resolved to the same PubChem Substance record. Within the SKG,
Clexane and Clivarine are already merged into one node (same URI). The inconsistency
is in the `rdfs:label` written by each partner's graphing notebook.

**This is fixable** once partners agree on a preferred label. The fix is a SPARQL
UPDATE to replace the two Radboud labels (or the Biovista label) across all named
graphs containing this entity, followed by a direct CSV patch — the same two-step
approach used for the HP_0002140 label above. No notebook re-run needed.

---

## Changes made — 2026-11-18 (graph-less Demokritos metadata; dummy graphs)

Prompted by partner feedback that gene nodes had a mixture of gene and protein names.
Mark raised the question and asked for the check against both the dumps and Virtuoso,
and set the constraint that the slow notebooks must not need re-running.

### Finding 1 — gene labels are consistent in our data; the mixture is `<http://temp/dummy-graph>`

The ML dumps and every partner data graph in Virtuoso label all gene nodes with the
UniProt recommended protein name. The mixed labels (Ensembl IDs, symbols, NCBI
descriptions) come from `<http://temp/dummy-graph>` (≈6.77M triples): a one-off load of
an old **GraphDB export including inferred statements** (GraphDB internals such as
`http://www.ontotext.com/_allTypes` are in it). It holds an old MONDO base (2025-12-02)
with reasoner output, inferred types/self-`owl:sameAs` on old unprefixed context URIs,
and pre-June gene/protein/drug labels. It survived the June purge because its URI does
not contain "simpathic". No current query reads it (`build_ml_set.rb` requires labels to
sit in a graph with an `skg-source`). **Removed 2026-11-18** by Mark (`CLEAR GRAPH` as `dba`
in Conductor). Verified afterwards: 0 triples left; `urn:mondo:hierarchy` (2,834,076) and
`all_metadata` (1,148,121) unchanged; gene nodes 2,829 → 2,821 (8 existed only in the stale
graph); ABAT (gene 18) now has one label instead of three. Only two genes still have two
labels, both minor UniProt naming variants (6328, 4697) also present in the dumps.

### Finding 2 — Demokritos metadata written without a graph → `<urn:dummy>`

Three Demokritos graphing notebooks (Disease-Gene, Drug-Disease, Drug-Gene) wrote
`simp:evidence` and `simp:source-relation` without `graph_name:`, so the bulk loader put
them in its default graph `<urn:dummy>`. `build_ml_set.rb` still saw them (its metadata
patterns are not graph-scoped), so the ML dumps were not affected, but 3,908 triples
(1,708 relations, 2,200 PubMed evidence links) existed **only** in `<urn:dummy>`.
`<urn:dummy>` also held 11,750 orphan triples about pre-June unprefixed context graphs
that no longer exist.

**Fixed without re-running any notebook:**

| Layer | Fix | Verified |
|---|---|---|
| Notebooks (in case of a future re-run) | `Utilities/Patches/patch_demokritos_graphless_metadata.py` adds `graph_name: general_context` to the 3 statements in each of the 3 notebooks | tested on scratch copies first; exactly 3 lines changed per notebook; re-run refuses (idempotent) |
| On-disk `.nq.large` files | `Utilities/Patches/patch_demokritos_graphless_nquads.rb` appends `<urn:simpathic:context:all_metadata>` to the 11,758 graph-less lines in `2026-disease-gene`, `2026-demokritos_drug-disease`, `2026-demokritos_drug-gene`. **Corrected copies are now in `demokritos/graph/NOV-20261118/`; the originals are back in place** (see "Provenance" below) | line counts unchanged; RDF N-Quads reader: 0 statements without a graph |
| Live Virtuoso | `Utilities/Patches/Fix_URN_Dummy_Graph_1_copy.sparql` copies the provider-prefixed triples into `all_metadata`; `..._2_clear.sparql` then empties `<urn:dummy>`. Run by Mark in Conductor 2026-11-18, with a check by Claude between the two steps (the `.sh` runner's `skg_loader` credentials returned 401) | ✅ after step 1: `all_metadata` 1,148,121 → 1,152,029, 0 left uncopied. After step 2: `urn:dummy` 23,500 → 0; `all_metadata` and `urn:mondo:hierarchy` unchanged; 0 Demokritos graphs without a `source-relation`; 0 metadata triples in any graph other than `all_metadata` |

Taxon check (same session): every gene node in Virtuoso carries `simp:in-taxon`
(Radboud 722, Demokritos 2,128, Biovista 575 — of which 136 non-human).

### Messy Demokritos relation names normalised

Partner request: merge suffixed relation types into their base name. Mark added
`ISA` → `IS_A` and lowercase → UPPERCASE. Rule: `X__INFER__` → `X`, `X__SPEC__` → `X`,
`ISA` → `IS_A`, `compared_with` → `COMPARED_WITH`, `higher_than` → `HIGHER_THAN`.
Every target already existed, so no new relation types. Only Demokritos used these
values (15 values, 239 graph/value pairs). All four layers use the same explicit
15-entry mapping, and the scripts abort on any unexpected value.

| Layer | Fix | Verified |
|---|---|---|
| Live Virtuoso | `Utilities/Patches/Fix_Demokritos_Relation_Names.sparql` (DELETE/INSERT with `VALUES`) | dry-run matched 239 pairs (105 graphs already had the target). Run by Mark in Conductor 2026-11-18. Virtuoso reported "delete 239, insert 236": 3 graphs carried both `ASSOCIATED_WITH__INFER__` and `__SPEC__`, which collapse into one insert. ✅ Verified after: `source-relation` 314,462 → 314,357 exactly as predicted; 0 messy values; all 308,731 partner graphs still have `ASSOCIATED_WITH` and a relation |
| `.nq.large` files | `Utilities/Patches/patch_demokritos_relation_names.rb`: 239 lines renamed in 7 Demokritos files; 45 lines that became exact duplicates dropped. **Corrected copies are now in `demokritos/graph/NOV-20261118/`; the originals are back in place** (see "Provenance" below) | 0 messy values in any partner file; all 7 files parse (RDF reader, validate on) |
| Notebooks (just in case) | `Utilities/Patches/patch_demokritos_relation_names_notebooks.py`: all 9 Demokritos relation notebooks normalise `row['RELATION']` as it's read | scratch-copy test; 1 line changed per notebook; idempotent; nil-safe |
| ML dumps | `Utilities/Patches/patch_relation_names_in_dump.rb` SEPT split → **new** `NOV_all_pairs_both_orientations_split_evidence.csv.large` (SEPT files kept as the "before" copy); merged regenerated with `merge_evidence.rb` → `NOV_..._merged_evidence.csv.large` | 833 `rels` cells changed, nothing else (other 10 columns byte-identical); split 1,107,422 rows, merged 1,042,001 (same as SEPT); 0 messy values; 0 rows lacking `ASSOCIATED_WITH` |

**`ASSOCIATED_WITH` base-relation check (Mark's request, same session):** ✅ in Virtuoso,
all 308,731 partner graphs have it (Radboud 48,471, Demokritos 10,269, Biovista 249,991).
✅ Every row of the SEPT and NOV dumps has it. ❌ The on-disk `.nq.large` files were
never patched by the 2026-09-14 fix: 5,442 graphs lack it (Radboud 3,562 in its
Drug-Gene, Drug-Disease and Drug-Phenotype files; Demokritos 1,880 across 8 files).
Only matters if the files are ever reloaded. **Decided by Mark: not patched** (see below).

### Provenance: September `.nq.large` files restored (2026-11-18)

Mark's decision: data the partners have already used (the September state) stays unchanged
as a provenance record, even where it's wrong, so that we can trace anything else the partners
noticed in it. Corrections go into new files. The in-place `.nq.large` edits above were
therefore reversed:

- The 7 Demokritos files in `demokritos/graph/` are the **September originals** again, restored
  from the backups (timestamps preserved: 2026-06-23). Verified they match this morning's
  state exactly: line counts 192,230 / 11,887 / 17,871 for the three graph-fix files; 11,758
  graph-less lines; 239 messy relation names.
- The corrected versions are in **`demokritos/graph/NOV-20261118/`** under the same file names.
  They're in a subfolder so a `*.nq.large` bulk load of `graph/` can't pick up both copies.
- The halfway `BEFORE-relnames` copies of the three double-patched files were deleted;
  `deprecated/` holds no `BEFORE-*` files now.
- `patch_demokritos_graphless_nquads.rb` and `patch_demokritos_relation_names.rb` patch in place,
  so both now abort unless given `--dry-run`. This stops them modifying the restored originals.
- The `ASSOCIATED_WITH` base-relation gap in the files is deliberately left unpatched, in both
  the originals and the NOV copies. If files are ever reloaded into Virtuoso, re-apply
  `Add_Missing_ASSOCIATED_WITH_Base_Relation.sparql` afterwards.
- SEPT ML dumps were never modified; the NOV dumps are the corrected versions.
- The live Virtuoso store holds the corrected state, as approved.

### Stray `|` in the dump `rels` column (fixed in NOV, 2026-11-18)

866 rows of the SEPT split dump (495 merged), all Demokritos, have a stray `|` token in
`rels`, e.g. `ASSOCIATED_WITH | | | CAUSES`. **Cause:** a bug in Claude's 2026-09-14
`statistics/05_results/add_associated_with_base.awk`. `split($7, parts, " | ")` treats
a multi-character separator as a regex, and `" | "` means "space OR space". So
multi-relation cells were split on single spaces, the `|` survived as a token, and it was
re-joined. JUNE has 0 such rows; Virtuoso was never affected (the awk only touched dumps).

- **SEPT dumps:** left as-is (provenance).
- **NOV dumps:** regenerated from SEPT by `patch_relation_names_in_dump.rb`, which now also
  drops `|` tokens (1,325 cells changed: 833 renamed, 866 de-piped, 374 rows both), then
  merged with `merge_evidence.rb`. **Verified row by row against JUNE**, the last dump
  before the bug: for all 1,107,422 rows, NOV `rels` = JUNE relations, normalised, plus
  `ASSOCIATED_WITH`, and the other 10 columns are identical. NOV merged: 1,042,001 rows,
  0 stray, 0 messy, 0 missing base.
- **The awk script** is fixed (`/ [|] /`) with a comment, and tested on sample rows; the
  buggy version remains in git history.

---

## Changes made — 2026-12-03 (Radboud EFO-coded diseases recovered)

**Why:** the Radboud disease audit (2026-11-18) found that 26,990 raw rows with EFO disease IDs had
been dropped, because the original mapping found MONDO for only 192 EFO IDs (exact-label search).
Radboud's data comes from the Open Targets Platform, which uses EFO as its disease vocabulary.
Mark asked for the EFO terms to be processed, with the code recorded in the Radboud disease notebook.

**Rule:** EFO → MONDO only where MONDO itself cross-references the EFO ID with `MONDO:equivalentTo`, the
MONDO term is not obsolete, and the mapping is unique. MONDO release 2025-12-02 (`<urn:mondo:hierarchy>`).
No label matching. This is release-independent, because EFO IDs are persistent. Spot check against
EFO via OLS: the sampled EFO terms are obsolete in EFO, and EFO's own "replaced by" equals our MONDO
term in all 20 checked (20 more were OLS server errors).

**Code:** new dated section at the end of `radboud/map_diseases-mondo.ipynb` (one markdown cell, two
code cells; inserted without changing the rest of the notebook). The code that ran was extracted from
those cells.

| Output | Content |
|---|---|
| `radboud/maps/diseases-efo-mondo-xref.map` | 914 EFO IDs → 914 MONDO terms (same columns as `diseases.map`) |
| `radboud/maps/diseases-efo-mondo-xref-report.tsv` | 477 unmapped EFO IDs (~7k rows): 466 no MONDO xref, 11 xref not `equivalentTo` |
| `radboud/graph/2026-12-efo-recovery/*.nq.large` | 19,407 Disease-Gene + 458 Drug-Disease graphs, statements copied verbatim from the two Radboud graphing notebooks; 35 + 24 rows skipped for unmapped gene/drug, as the notebooks would |

**Provenance:** `maps/diseases.map` and the September `graph/*.nq.large` files are unchanged. Before
loading, no new context URI existed in Virtuoso.

**Loaded additively by Mark; verified 2026-12-03:** Radboud graphs 48,471 → 68,336; all partner graphs
308,731 → 328,596; `all_metadata` 1,151,924 → 1,192,112; disease nodes 4,957 → 5,702 (+745 new MONDO
diseases); 0 graphs without `ASSOCIATED_WITH`; 0 metadata outside `all_metadata`. (A first count
expected 5,701 because the shell's wrapped `grep` missed one node; recounted in Ruby: 913 recovered
diseases, 745 new.)

---

## Changes made — 2026-12-03 (partner synonym patch applied)

**Input:** the partners' reviewed patch file, `synonym-patch/inputs/partner-patch.tsv` (256 rows,
"Review Result" = MERGE 118 / LINK 125 / SKIP 13), and their decisions: keep non-human data; never merge a
disease with a phenotype; add **Disease -CAUSES-> Phenotype** instead (LINK); "consult HPO" for missing
links; ignore SKIP. Mark's rulings on rows that couldn't be applied as written: MERGE wins where a pair
is marked both MERGE and LINK (2); skip the 10 HP⇄HP LINK rows; don't apply 2 LINKs that would be false
as CAUSES (hyper-beta-alaninemia→Hyperalaninemia; complement factor I deficiency→Hypofibrinogenemia);
"consult HPO" = pairs in the SKG that MONDO cross-references or whose labels match exactly. Graph name
"partner-manual-curation" (Mark).

**Generator:** `synonym-patch/build_partner_patch.rb` (reads Virtuoso read-only) → `synonym-patch/out/`:
`2026-12_partner-patch_merges.sparql`, `2026-12_partner-manual-curation.nq`, `REPORT.md` (the report for
the partners: everything not applied as written, and the 24 added links).

| Applied (by Mark in Conductor / loader; verified) | Count |
|---|---|
| MERGE: synonym → canonical in every partner graph (46,168 triples moved; synonym labels replaced by the canonical's; `original-id` kept) | 118 |
| LINK graphs `urn:simpathic:context:pmc_<MONDO>_<HP>`, skg-source "partner-manual-curation", source-relation CAUSES + ASSOCIATED_WITH | 135 (111 partner + 24 added) |
| Merge records `synonym dcterms:isReplacedBy canonical` + provenance, graph `urn:simpathic:partner-manual-curation` | 122 triples |

Verified: 0 synonym triples left in partner graphs; partner-graph triples 6,917,924 → 6,919,544 (only the
LINK additions); partner graphs 328,596 → 328,731; `all_metadata` 1,192,112 → 1,192,517; 0 self-loops;
every canonical has one label; `urn:mondo:hierarchy` untouched (2,412 synonym triples there are MONDO's own).

**Rule learned the same day: re-run `2026-12_partner-patch_merges.sparql` after ANY additive load.** It is
idempotent. The Orphanet recovery (below) re-introduced the merged-away protein `uniprot:A0A0A0MSE3` (56
triples in 8 graphs, because Radboud's `genes.map` maps AGTR1 to it); re-running the merge file fixed it
(verified 0 synonym triples, triple count unchanged at 6,948,294).

---

## Changes made — 2026-12-03 (Radboud retired Orphanet codes recovered)

**Why:** Mark asked why 1,308 Orphanet rows were dropped, given that the notebook has an Orphanet mapping
section. That section (BioPortal ORDO, then the Monarch mappings API) mapped 4,011 codes. The 162 codes left
in the graphed raw files are **retired in Orphanet**: 149 carry a MONDO `equivalentObsolete` xref (MONDO
records which disease each retired code meant), and 13 have no MONDO xref. Same root cause as EFO:
Radboud's Open Targets release used identifiers that have since been retired.

**Rule:** MONDO `equivalentObsolete`/`equivalentTo` xref, non-obsolete MONDO term, unique; then the partners'
MERGE decisions are applied to the disease. Code: new cells in the dated section of
`radboud/map_diseases-mondo.ipynb`. The graph cell was derived mechanically from the EFO cell (only the
map, folder and file names differ).

| Output | Content |
|---|---|
| `radboud/maps/diseases-orphanet-mondo-xref.map` | 149 Orphanet codes → 143 MONDO terms |
| `radboud/maps/diseases-orphanet-mondo-xref-report.tsv` | 13 codes / 58 rows with no MONDO xref |
| `radboud/graph/2026-12-orphanet-recovery/` | 1,250 Disease-Gene graphs (no Drug-Disease rows; that file is empty) |

**Loaded additively by Mark; verified:** Radboud graphs 68,336 → 69,586; partner graphs 328,731 → 329,981;
`all_metadata` 1,192,517 → 1,195,017; disease nodes 5,756 (= 5,702 − 69 MONDO merged away + 123 new).

**Still unmapped in Radboud's Disease column:** 477 EFO IDs (~7k rows), 13 Orphanet codes (58 rows),
OBI 333, OTAR 82, NCIT 1 rows.

## Changes made — 2026-12-03 (new ML dumps: `DEC_*`)

**Why:** the store changed (EFO + Orphanet recovery, partner synonym patch), so the ML dumps were rebuilt
from Virtuoso. Earlier dumps (JUNE, SEPT, NOV) are kept untouched as provenance. `build_ml_set.rb` now
takes `OUTPUT` and `CANONICAL_FILE` from the environment and refuses to overwrite an existing file;
`generate_canonical_lookup.rb` takes `OUTPUT`. `Utilities/Queries/DEC_canonical_disease.tsv` is identical
to `canonical_disease.tsv` (108 mappings).

| File (`Utilities/Queries/`) | Rows |
|---|---|
| `DEC_all_pairs_both_orientations_split_evidence.csv.large` (`build_ml_set.rb`) | 1,189,080 (NOV 1,107,422) |
| `DEC_all_pairs_both_orientations_merged_evidence.csv.large` (`merge_evidence.rb`) | 1,123,521 (NOV 1,042,001) |

**Verified against NOV (split file):**
- 11 columns on every row; no empty names; 0 self-loops; `ASSOCIATED_WITH` on every row; every relation
  name matches `[A-Z_]+`, no duplicates within a cell; sources only Biovista / Demokritos / Radboud /
  partner-manual-curation.
- 0 rows mention any of the 118 merged-away synonym URIs (NOV: 118 distinct) or `uniprot:A0A0A0MSE3`.
- Every NOV row is accounted for: 1,087,509 rows are in DEC with the same (entity1, entity2, evidence) and
  the **same relation set**; the other 19,911 all involve a merged-away URI and are in DEC under the
  canonical URI. Nothing was lost.
- Changes are where expected: Disease↔Gene/Protein +~20k per orientation (EFO + Orphanet recovery);
  Disease↔Drug +430 per orientation (EFO Drug-Disease); Disease↔Phenotype +135 per orientation (the
  CAUSES links: 270 `partner-manual-curation` rows, all with CAUSES); Drug↔Gene/Protein −22 and
  Drug↔Phenotype −8 per orientation (rows collapsed by merges). Distinct disease nodes 4,948 → 5,750.
- Relation order inside `rels` is now alphabetical on every row (NOV: mostly). Virtuoso's `GROUP_CONCAT`
  order is not guaranteed; the sets are identical, so this is cosmetic.

**Merged file:** 11 columns on every row, no duplicate canonical pairs, `ASSOCIATED_WITH` on every row.
