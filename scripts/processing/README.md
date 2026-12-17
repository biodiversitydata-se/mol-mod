# Data processing scripts

Scripts for turning an uploaded file into an import archive, including
taxonomic annotation with [nf-core/ampliseq](https://nf-co.re/ampliseq) on an
HPC cluster. The step-by-step workflow, from uploaded file to published
dataset, is described in
[`docs/data-management.md`](../../docs/data-management.md); this file
describes the scripts, their setup and their checks.

| File | Purpose |
| --- | --- |
| `asv-input-processing.R` | Main script; a dated copy is kept with each dataset |
| `ampliseq-config-generator.R` | Writes `ampliseq/params.yaml` (sourced by the main script) |
| `ampliseq-hpc.sh` | Runs ampliseq on the cluster: `push`, `start`, `status`, `fetch` |
| `ampliseq-sbdi-annotation.R` | Builds `annotation.tsv` from ampliseq 3.x output (run by `fetch`) |
| `submission-checks.R` | Lists likely mistakes in the submitted data for review (sourced) |
| `change-log.R` | Logs corrections of the provider's data: `change_value()`, `record_change()` (sourced) |
| `changes-email-generator.R`, `changes-email-template.html` | Draft email asking the provider to confirm the changes before import (sourced) |
| `asv-db-query.R` | Read-only queries to the ASV portal database (sourced) |
| `taxonomy-corrections.R`, `pr2-correction-lookup.tsv` | Fix genus/species splitting for PR2 and COIDB (sourced) |
| `output-checks.R` | Compares counts across output tables (sourced) |
| `taxonomy-check.R` | Compares the provider's taxonomy with our annotation (sourced) |
| `handover-email-generator.R`, `handover-email-template.html` | Draft handover email to the data provider (call commented out in section 16; run once the IPT resource exists) |
| `published-email-generator.R`, `published-email-template.html` | Draft email telling the provider the dataset is published, with GBIF (DOI) and ASV portal links (run after `make export`) |
| `zip-ds.sh` | Archives imported datasets for reproducibility |
| `reannotation-processing.R` | Prepares re-annotations for `make reannot` |
| `input/`, `output/` | Dummy data for testing; dry-run the `.xlsx` output, as the tiny `.tar.gz` is not recognised as a tar file by the importer |

## One-time setup

**R** needs `data.table`, `openxlsx` and `jsonlite`. Personal and site-specific
settings go in your `~/.Renviron`: copy the lines from
[`.Renviron.template`](.Renviron.template), fill in the values (open the file
with `usethis::edit_r_environ()`) and restart R. Keep comments on their own
lines; R does not strip comments after a value.

`~/.Renviron` is read only by R. `ampliseq-hpc.sh` reads shell variables
(`AMPLISEQ_*`, see below), which are only needed to change its defaults.

**SSH** alias in `~/.ssh/config`; the defaults are for Arrhenius (NAISS):

```
Host arrhenius
  User <user>
  Hostname login.hpc.arrhenius.naiss.se
  ControlMaster auto
  ControlPath ~/.ssh/cm-%r@%h:%p
  ControlPersist 12h
```

Arrhenius asks for a verification code (2FA) at each login, which the script
cannot answer. The `Control*` lines let it reuse a connection opened by hand:
run `ssh -N -f arrhenius` (asks for the code; lasts 12 hours) before using
the script, and `ssh -O exit arrhenius` to close it.

**On the cluster**, `~/SBDI` is a link to the project's folder
(`/nobackup/proj/disk/<project>/shared/projects/sbdi`), with
`asv-portal/initial-annotations/`, `asv-portal/annotation-updates/` and one
shared Nextflow environment file, `asv-portal/nxf_env_arrhenius`, that keeps
Nextflow files and container images in project storage (Apptainer on
Arrhenius cannot run images from `/home`):

```sh
export NXF_OPTS='-Xms1g -Xmx4g'
export NXF_HOME='/nobackup/proj/disk/<project>/shared/projects/sbdi/asv-portal/nxf_files_arrhenius'
export NXF_APPTAINER_CACHEDIR="$NXF_HOME/apptainer"
export APPTAINER_CACHEDIR="$NXF_HOME/apptainer-cache"
```

Do not set `TMPDIR` there: the Slurm jobs inherit it, and the `naiss`
profile uses the node-local `TMPDIR`.

Nextflow also reads `$NXF_HOME/config` for every run. It holds workarounds
that apply to all datasets; currently that the `FORMAT_TAXONOMY*` steps take
their image from Docker Hub
(`ext.singularity_pull_docker_container = true`), because
`containers.biocontainers.pro` serves an expired certificate.

Optional: `alias ampliseq-hpc=/path/to/mol-mod/scripts/processing/ampliseq-hpc.sh`
in `~/.bash_profile`.

## Checks and changes

The main script stops on errors that rule out a valid import (missing sheets
or columns, duplicated IDs, ASVs with reads but no sequence).
`submission-checks.R` lists likely mistakes that need judgement in
`output/submission-checks.txt` (in both passes):

- **WARN**: probably wrong, e.g. a primer name that in the database belongs to
  another sequence, a marker that differs from section 1, duplicated ENA
  links, samples without country (required by GBIF), swapped coordinates,
  non-integer counts, samples or ASVs that differ between sheets.
- **REVIEW**: new or unusual values to check by hand, e.g. primers, markers or
  institutions not yet in the database (with the organisation name from ROR),
  or columns that vary between samples where Excel autofill may have been used.
- **OK**: passed checks worth confirming: the organisation name for the ROR ID,
  and three random samples looked up in ENA (the run in `associatedSequences`
  belongs to the sample in `materialSampleID`, and ENA's collection date and
  coordinates match the event). A mismatch there is a WARN, e.g. shifted rows.

In the second pass, `taxonomy-check.R` compares the provider's taxonomy with
our annotation per rank (agreement where both are assigned, and ASVs that only
one side assigned) and lists the most common disagreements, in
`output/taxonomy-check.txt`. There are no fixed limits: as a guide, expect
near-complete agreement at kingdom and phylum, fewer of our assignments at low
ranks (classifier confidence cut-offs), and differences in naming. Many
disagreements at high ranks may point to a wrong marker, reference database
or settings.

Correct the data in section 14 with
`change_value(table, field, old, new, reason)`, e.g.
`change_value(dna, "pcr_primer_reverse", "GGACTACHVGGGTWTCTAAT", "GACTACHVGGGTATCTAATCC", "Primer sequence did not match the primer name (805R)")`.
Changes that are not a simple value replacement (e.g. removed samples) are
made in code and logged with `record_change(table, field, old, new, reason, n)`.
Each change is listed in `output/changes.txt` and in the email draft, by the
provider's sheet names.

## Annotation settings

`ampliseq-config-generator.R` reads `api.annotation_overview` on the server
(read-only) and uses the setup shared by most ampliseq-annotated datasets with
the same marker, so new datasets match existing ones: reference database
(e.g. `PR2 v5.1.0` → `pr2=5.1.0`), classifier (`DADA2:assignTaxonomy` →
`dada_ref_taxonomy`; `VSEARCH:sintax` → `sintax_ref_taxonomy` +
`skip_dada_taxonomy`) and options (`cut_its`). Presets add `addsh` (ITS) and
`skip_barrnap` (ITS, COI); primers come from the dataset. Without a server
connection, fallback presets are used with a warning; keep them current after
re-annotations.

## Running on the cluster

`start` runs `nextflow run nf-core/ampliseq -r <version> -profile <profile>
-params-file params.yaml -resume` in a `screen` session named after the
dataset, with all output in `run.log`. `-resume` means `start` also continues
a failed run. `fetch` will not overwrite `input/annotation.tsv` without `-f`.

Defaults (Arrhenius), overridable as shell variables:

| Variable | Default |
| --- | --- |
| `AMPLISEQ_CONFIG_DIR` | `ampliseq` (set the same in `~/.Renviron` if changed) |
| `AMPLISEQ_SSH_HOST` / `AMPLISEQ_TRANSFER_HOST` | `arrhenius` / `arrhenius` |
| `AMPLISEQ_REMOTE_DIR` | `SBDI/asv-portal/initial-annotations` (relative to remote home) |
| `AMPLISEQ_NXF_ENV` | `SBDI/asv-portal/nxf_env_arrhenius` |
| `AMPLISEQ_MODULES` | 2.x: `Nextflow/25.10.6-eb` (loads Java); 3.x: `Java/21.0.11-bdist`. Apptainer needs no module |
| `AMPLISEQ_NXF_LAUNCHER` | `SBDI/asv-portal/bin/nextflow` (3.x only) |
| `AMPLISEQ_NXF_VER` | `26.10.8` (3.x only) |
| `AMPLISEQ_PROFILE` | `naiss` |

The `naiss` profile (nf-core/configs) submits each task to Slurm, billed to
`project:` in `params.yaml`. On Arrhenius this must be the CPU account,
`<NAISS project>-cpu`: the profile only applies its CPU settings to names
ending in `-cpu`.

`push` also copies `ampliseq/nextflow.config` if present; Nextflow reads it
from the launch directory (e.g. for more memory for a process).

Use ampliseq 2.18.0 or 3.x, also for COI. Older releases do not run on
Arrhenius as they are: with the `apptainer` engine they pull Docker Hub
images that have been removed, and 2.12.0 also fails with Nextflow 25.10 and
cannot download COIDB 221216 from `figshare.scilifelab.se`.

ampliseq 3.0 removed `--sbdiexport`, which wrote `results/SBDI/annotation.tsv`.
For 3.x runs, `fetch` copies the taxonomy table (`dada2/` or `sintax/`), the
reference description (`ref_taxonomy*.txt`) and `barrnap/summary.tsv` to
`input/ampliseq/`, and `ampliseq-sbdi-annotation.R` builds the same table
from them, following 2.18.0's `bin/sbdiexportreannotate.R`. One difference:
for databases whose top rank is a domain (GTDB, SILVA; in 3.x also
SBDI-GTDB), `kingdom` is the domain. The generator writes 3.x parameter names
(`primer_fwd`, `primer_rev`, no `sbdiexport`) when a 3.x version is chosen.

ampliseq 3.1 and later need Nextflow 26.04 or later, which Arrhenius has no
module for. 3.x runs therefore use the official Nextflow launcher
(`nextflow` from the Nextflow release on GitHub, 17 kB) in
`asv-portal/bin/`, which downloads the version given in `NXF_VER` (about
50 MB) to `NXF_HOME` on first use.

All runs share one copy of the pipeline in `NXF_HOME`, checked out at the
version of the latest `start`: do not start a run with another ampliseq
version while one is running.

**Troubleshooting**

- Screen window silent or showing "Lmod is automatically replacing ...":
  harmless; output is in `run.log` (`ampliseq-hpc.sh status`, or
  `tail -n 30 run.log` in the remote dataset folder).
- Jobs `PENDING`: queued (`squeue -u $USER`).
- `retries: 1` on a task is normal. If the run fails, read the end of
  `run.log`, fix, and `start` again.
- Jobs rejected for the account: check `NAISS_PROJECT` / `project:` in
  `params.yaml` (`-cpu` suffix on Arrhenius).
- "Cannot switch to revision": the pipeline copy in `NXF_HOME/assets` has
  files git does not know (e.g. copied from another cluster); use a clean
  `NXF_HOME`.

## Taxonomy corrections

ampliseq's SBDI export mis-splits some names into genus and epithets:

- **PR2** (18S): inconsistent underscores and genus names
  ([pr2database#56](https://github.com/pr2database/pr2database/issues/56),
  [ampliseq#921](https://github.com/nf-core/ampliseq/issues/921)). Known cases
  are fixed from `pr2-correction-lookup.tsv`.
- **COIDB** (COI): genera like `Naididae_X` end up as epithets
  ([ampliseq#923](https://github.com/nf-core/ampliseq/issues/923)); fixed by
  rule.

For PR2, the run's `input/ASV_tax.pr2_*.tsv` (DADA2 output, fetched by
`fetch`) is checked against the lookup table, with a warning for uncovered
genus/species combinations. Check them, add rows to
`pr2-correction-lookup.tsv`, commit, and rerun the second pass.

`reannotation-processing.R` applies the same corrections; put the run's
`results/dada2/ASV_tax.pr2_*.tsv` in its `input/` for the PR2 check.
