# Render out/REPORT.md as a self-contained HTML page for the partners (out/REPORT.html).
# The tables come straight from REPORT.md (no retyping); a partner-facing summary is added on top.
# MONDO/HP identifiers become links to their OBO PURLs. Usage: ruby render_report_html.rb
require 'cgi'

src = File.read(File.join(__dir__, 'out/REPORT.md'))
h = ->(s) { CGI.escapeHTML(s.to_s) }
inline = lambda do |s|
  t = h.(s)
  t = t.gsub(/\*\*(.+?)\*\*/, '<strong>\1</strong>').gsub(/`([^`]+)`/, '<code>\1</code>')
  t.gsub(/\b((?:MONDO|HP)_\d{7})\b/) { %(<a href="http://purl.obolibrary.org/obo/#{$1}">#{$1}</a>) }
end

body = []
lines = src.lines.map(&:chomp)
i = 0
while i < lines.size
  l = lines[i]
  if l.start_with?('# ') then i += 1; next # title is set below
  elsif l.start_with?('Built ') then i += 1; next
  elsif l.start_with?('|')
    tbl = []
    while i < lines.size && lines[i].start_with?('|') do tbl << lines[i]; i += 1 end
    cells = ->(r) { r.sub(/\A\|/, '').sub(/\|\z/, '').split(' | ').map(&:strip) }
    head = cells.(tbl[0]); rows = tbl.drop(2).map(&cells)
    body << %(<div class="tw"><table><thead><tr>#{head.map { |c| "<th>#{inline.(c)}</th>" }.join}</tr></thead><tbody>)
    rows.each { |r| body << "<tr>#{r.map { |c| "<td>#{inline.(c)}</td>" }.join}</tr>" }
    body << '</tbody></table></div>'
    next
  elsif (m = l.match(/\A(#+) (.*)/))
    lvl = [m[1].size, 3].min
    body << "<h#{lvl}>#{inline.(m[2])}</h#{lvl}>"
  elsif !l.strip.empty?
    para = [l]
    para << lines[i += 1] while i + 1 < lines.size && !lines[i + 1].strip.empty? && !lines[i + 1].start_with?('|', '#')
    body << "<p>#{inline.(para.join(' '))}</p>"
  end
  i += 1
end

html = <<~HTML
  <!DOCTYPE html>
  <html lang="en">
  <head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>SKG synonym patch report</title>
  <style>
    :root { --bg:#ffffff; --fg:#1d2433; --muted:#5b6475; --line:#dde2ea; --head:#f3f5f9; --accent:#1f5fa8; --note:#fff7e0; --noteline:#e8c766; }
    @media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) { --bg:#15181e; --fg:#e4e7ec; --muted:#a3acbb; --line:#2c323d; --head:#1d2129; --accent:#7fb0ec; --note:#2b2615; --noteline:#7a6524; } }
    :root[data-theme="dark"] { --bg:#15181e; --fg:#e4e7ec; --muted:#a3acbb; --line:#2c323d; --head:#1d2129; --accent:#7fb0ec; --note:#2b2615; --noteline:#7a6524; }
    body { background:var(--bg); color:var(--fg); font:15px/1.55 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; margin:0; }
    main { max-width:1000px; margin:0 auto; padding:32px 16px 64px; }
    h1 { font-size:1.6rem; margin:0 0 4px; } h2 { font-size:1.25rem; margin:36px 0 8px; border-bottom:1px solid var(--line); padding-bottom:4px; }
    h3 { font-size:1.05rem; margin:24px 0 6px; } p { margin:8px 0; } .meta { color:var(--muted); margin-bottom:20px; }
    a { color:var(--accent); } code { font-family:ui-monospace, SFMono-Regular, Menlo, monospace; font-size:.9em; }
    .tw { overflow-x:auto; margin:8px 0 16px; } table { border-collapse:collapse; width:100%; font-size:.92rem; }
    th, td { border:1px solid var(--line); padding:6px 8px; text-align:left; vertical-align:top; } th { background:var(--head); }
    .note { background:var(--note); border-left:4px solid var(--noteline); padding:10px 14px; margin:16px 0; }
    ul { margin:6px 0; padding-left:22px; } li { margin:3px 0; }
  </style>
  </head>
  <body><main>
  <h1>SIMPATHIC SKG: partner synonym patch report</h1>
  <p class="meta">Patch applied to the SKG triple store and verified on 2026-12-03. Built from your reviewed patch file (256 rows: 118 MERGE, 125 LINK, 13 SKIP).</p>

  <h2>Summary</h2>
  <p>Your reviewed file was applied as agreed: MERGE rows merged, LINK rows added as <strong>Disease &ndash;CAUSES&rarr; Phenotype</strong>, SKIP rows ignored. A few rows could not be applied exactly as written; they are listed below so you can check our handling.</p>
  <ul>
    <li><strong>MERGE (118):</strong> in every partner graph, the synonym URI was replaced by the canonical one; the synonym's label was replaced by the canonical's. The original source identifiers are kept. Each merge is recorded as <code>synonym dcterms:isReplacedBy canonical</code> in the named graph <code>urn:simpathic:partner-manual-curation</code>.</li>
    <li><strong>LINK (135 = 111 from your file + 24 added):</strong> each link is a new edge graph <code>urn:simpathic:context:pmc_&lt;MONDO&gt;_&lt;HP&gt;</code> with source <code>partner-manual-curation</code> and relations <code>CAUSES</code> + <code>ASSOCIATED_WITH</code>. No disease and phenotype nodes were merged.</li>
    <li><strong>"Consult HPO" (24 added links):</strong> disease/phenotype pairs already in the SKG where MONDO itself cross-references the HP term, or the labels match exactly, and your file did not already cover the HP term.</li>
  </ul>
  <div class="note"><strong>Please look at:</strong> the 10 LINK rows joining two HP terms (skipped, since &ldquo;Disease CAUSES Phenotype&rdquo; does not fit two phenotypes), the 2 LINK rows we did not apply because &ldquo;CAUSES&rdquo; would be false, and the 2 pairs marked both MERGE and LINK (merged). Tell us if you want any of these handled differently. &ldquo;Line&rdquo; numbers refer to your patch file, with the header as line 1.</div>
  <p>Also in this release (not part of the patch): about 21,000 Radboud edges that had been dropped are now included. Radboud&rsquo;s Open Targets data used <strong>retired EFO and Orphanet identifiers</strong>; these were mapped to current MONDO diseases using MONDO&rsquo;s own cross-references (<code>equivalentTo</code> for EFO, <code>equivalentObsolete</code> for retired Orphanet codes).</p>

  #{body.join("\n")}
  </main></body>
  </html>
HTML
File.write(File.join(__dir__, 'out/REPORT.html'), html)
puts "wrote out/REPORT.html (#{html.bytesize} bytes, #{body.count { |b| b.start_with?('<tr>') }} table rows)"
