# SIMPATHIC SKG: partner synonym patch, 2026-12 (build report)

Built 2026-12-03 from `inputs/partner-patch.tsv` (256 rows: 118 MERGE, 13 SKIP, 125 LINK).

| Applied | Count |
| --- | --- |
| MERGE (synonym replaced by canonical in all partner graphs) | 118 |
| LINK Disease-CAUSES->Phenotype from the partner file | 111 |
| LINK added from MONDO's HP cross-references / exact label matches ("consult HPO") | 24 (tier A 14, tier B 10) |
| **LINK graphs written** (`pmc_*`, skg-source "partner-manual-curation") | **135** |

## Not applied, per the agreed rules

### LINK rows joining two HP terms (10): skipped
"Disease CAUSES Phenotype" does not fit two phenotypes; several are parent and child in HPO already.

| Line | Term 1 | Term 2 | Names |
| --- | --- | --- | --- |
| 183 | HP_0002059 | HP_0002120 | Brain atrophy / Cerebral atrophy / Cerebral cortical atrophy |
| 184 | HP_0002059 | HP_0012444 | Brain atrophy / Cerebral atrophy / Cerebral cortical atrophy |
| 188 | HP_0001268 | HP_0100543 | Cognitive impairment / Mental deterioration |
| 190 | HP_0003510 | HP_0004322 | Severe short stature / Short stature |
| 191 | HP_0000565 | HP_0020045 | Esodeviation / Esotropia |
| 213 | HP_0001319 | HP_0008947 | Floppy infant / Neonatal hypotonia |
| 214 | HP_0000752 | HP_0002487 | Hyperactivity / Hyperkinetic movements |
| 216 | HP_0000505 | HP_0000618 | Blindness / Visual impairment |
| 218 | HP_0000717 | HP_0000729 | Autism / Autistic behavior |
| 221 | HP_0001374 | HP_0001385 | Congenital hip dislocation / Hip dysplasia |

### LINK rows that would assert something false as CAUSES (2): not applied

| Line | Disease | Phenotype | Reason |
| --- | --- | --- | --- |
| 155 | MONDO_0009378 | HP_0003348 | hyper-beta-alaninemia vs Hyperalaninemia: beta-alanine and alanine are different metabolites, so "CAUSES" would be false |
| 163 | MONDO_0012594 | HP_0011900 | complement factor I deficiency vs Hypofibrinogenemia: unrelated (complement factor I is not coagulation factor I, fibrinogen); the partners' own review note says so |

### Pairs marked both MERGE and LINK (2): MERGE applied, LINK row dropped

| LINK line | Term 1 | Term 2 | Names |
| --- | --- | --- | --- |
| 200 | MONDO_0005516 | MONDO_0018230 | osteochondrodysplasia / Skeletal dysplasia |
| 211 | MONDO_0008243 | MONDO_0017276 | Frontotemporal dementia / Pick disease |

### SKIP rows (13): ignored as instructed

| Line | Canonical | Synonym | Names |
| --- | --- | --- | --- |
| 13 | MONDO_0001328 | MONDO_0012203 | familial hyperthyroidism due to mutations in TSH receptor / generalized resistance to thyroid hormone / thyroid hormone resistance syndrome |
| 14 | MONDO_0010619 | MONDO_0019642 | vitamin D-dependent rickets, type 2 / X-linked dominant hypophosphatemic rickets / X-linked hypophosphatemic rickets |
| 41 | MONDO_0005520 | MONDO_0100471 | rickets / vitamin D deficiency |
| 46 | MONDO_0011208 | MONDO_0017836 | erythrokeratoderma en cocardes / malignant atrophic papulosis |
| 50 | MONDO_0019187 | MONDO_0019628 | Axenfeld-Rieger syndrome / Rieger anomaly |
| 51 | MONDO_0010002 | MONDO_0017851 | erythrokeratodermia variabilis / Rothmund-Thomson syndrome |
| 52 | MONDO_0009529 | MONDO_0009606 | methemoglobinemia due to deficiency of methemoglobin reductase / pyruvate dehydrogenase E3 deficiency |
| 55 | MONDO_0007700 | MONDO_0010162 | hawkinsinuria / tyrosinemia type III |
| 57 | MONDO_0018993 | MONDO_0019941 | Charcot-Marie-Tooth disease type 2 / hereditary sensory and autonomic neuropathy type 2 |
| 59 | MONDO_0016670 | MONDO_0019537 | hemoglobin D disease / sickle cell-hemoglobin d disease syndrome |
| 63 | MONDO_0008428 | MONDO_0018800 | Kallmann syndrome / septooptic dysplasia |
| 67 | MONDO_0010992 | MONDO_0011049 | Ayme-Gripp syndrome / Fine-Lubinsky syndrome |
| 71 | MONDO_0015253 | MONDO_0019403 | congenital dyserythropoietic anemia / Diamond-Blackfan anemia |

## Links added by "consulting HPO" (24)

Pairs where both nodes are in the SKG and MONDO itself cross-references the HP term (tier A), or the HP label
equals the MONDO label or a MONDO exact synonym (tier B), and the partners' file does not already cover the HP term.

| Disease | Phenotype | Evidence |
| --- | --- | --- |
| MONDO_0000688 inborn organic aciduria | HP_0001992 Organic aciduria | B: HP label = MONDO label or exact synonym |
| MONDO_0001566 hypercalcemia disease | HP_0003072 Hypercalcemia | A: MONDO cross-references this HP term |
| MONDO_0001595 choreatic disease | HP_0002072 Chorea | A: MONDO cross-references this HP term |
| MONDO_0002203 constipation disorder | HP_0002019 Constipation | A: MONDO cross-references this HP term |
| MONDO_0002465 bronchiolitis | HP_0011950 Unusual bronchiolitis | A: MONDO cross-references this HP term |
| MONDO_0002473 cystic kidney disease | HP_0000107 Renal cyst | B: HP label = MONDO label or exact synonym |
| MONDO_0003689 familial hemolytic anemia | HP_0004804 Congenital hemolytic anemia | B: HP label = MONDO label or exact synonym |
| MONDO_0004845 aphthous stomatitis | HP_0000155 Oral ulcer | B: HP label = MONDO label or exact synonym |
| MONDO_0005030 fetal growth restriction | HP_0001511 Intrauterine growth retardation | B: HP label = MONDO label or exact synonym |
| MONDO_0005098 stroke disorder | HP_0001297 Stroke | A: MONDO cross-references this HP term |
| MONDO_0005260 autism | HP_0000717 Autism | A: MONDO cross-references this HP term |
| MONDO_0005310 atrial flutter | HP_0004749 Atrial flutter | A: MONDO cross-references this HP term |
| MONDO_0005345 hypospadias | HP_0000047 Hypospadias | A: MONDO cross-references this HP term |
| MONDO_0005469 orthostatic hypotension | HP_0001278 Orthostatic hypotension | A: MONDO cross-references this HP term |
| MONDO_0005804 hyperprolactinemia | HP_0000870 Increased circulating prolactin concentration | A: MONDO cross-references this HP term |
| MONDO_0005937 REM sleep behavior disorder | HP_5200291 REM sleep behavior disorder | B: HP label = MONDO label or exact synonym |
| MONDO_0006791 hyperemesis gravidarum | HP_0012188 Hyperemesis gravidarum | A: MONDO cross-references this HP term |
| MONDO_0007743 attention deficit-hyperactivity disorder | HP_0007018 Attention deficit hyperactivity disorder | B: HP label = MONDO label or exact synonym |
| MONDO_0009047 cryptorchidism | HP_0000028 Cryptorchidism | A: MONDO cross-references this HP term |
| MONDO_0011122 obesity disorder | HP_0001513 Obesity | A: MONDO cross-references this HP term |
| MONDO_0016576 split hand-foot malformation | HP_0100257 Ectrodactyly | B: HP label = MONDO label or exact synonym |
| MONDO_0019542 acute liver failure | HP_0004448 Fulminant hepatic failure | B: HP label = MONDO label or exact synonym |
| MONDO_0020678 sensorineural hearing loss disorder | HP_0000407 Sensorineural hearing impairment | A: MONDO cross-references this HP term |
| MONDO_0700081 newborn respiratory distress syndrome | HP_0002643 Neonatal respiratory distress | B: HP label = MONDO label or exact synonym |

### Candidates not added (2)

| Disease | Phenotype | Why not |
| --- | --- | --- |
| MONDO_0005712 congenital nystagmus | HP_0000639 Nystagmus | A: MONDO cross-references this HP term; HP term already linked by the partners to MONDO_0004843 |
| MONDO_0009378 hyper-beta-alaninemia | HP_0003348 Hyperalaninemia | B: HP label = MONDO label or exact synonym; excluded (this pair was rejected as a false CAUSES) |
