#!/usr/bin/env Rscript
# Builds the ASV portal annotation table (annotation.tsv) from nf-core/ampliseq
# 3.x output, in the format that ampliseq 2.x wrote as results/SBDI/annotation.tsv
# with --sbdiexport (removed in ampliseq 3.0). Follows ampliseq 2.18.0's
# bin/sbdiexportreannotate.R.
#
# Usage:
#   Rscript ampliseq-sbdi-annotation.R <results_dir> <out_file> <ampliseq_version> [cut_its]
#
# <results_dir> holds the ampliseq output subfolders used here (as fetched by
# ampliseq-hpc.sh):
#   assignsh/ASV_tax_species_SH*.tsv (with addsh), dada2/ASV_tax_species.<db>.tsv
#     or dada2/ASV_tax.<db>.tsv, with dada2/ref_taxonomy.<db>.txt; or
#   sintax/ASV_tax_sintax.<db>.tsv with sintax/ref_taxonomy.<db>.txt
#   barrnap/summary.tsv (optional; barrnap e-values per ASV)
# <ampliseq_version> is the release that was run, e.g. 3.2.0.
# [cut_its] is the run's cut_its value (e.g. its2), if any.

suppressPackageStartupMessages(library(data.table))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 3) {
  stop("Usage: Rscript ampliseq-sbdi-annotation.R <results_dir> <out_file> <ampliseq_version> [cut_its]")
}
results_dir <- args[1]
out_file <- args[2]
wf_version <- paste0("v", sub("^v", "", args[3]))
cut_its <- if (length(args) >= 4 && !args[4] %in% c("", "none")) args[4] else ""

# Exactly one file matching pattern in dir, or NA if none
find_one <- function(dir, pattern) {
  files <- list.files(file.path(results_dir, dir), full.names = TRUE)
  files <- files[grepl(pattern, basename(files), perl = TRUE)]
  if (length(files) > 1) {
    stop("More than one file matches ", pattern, " in ", dir, ": ", paste(basename(files), collapse = ", "))
  }
  if (length(files) == 0) NA_character_ else files
}

# Taxonomy table and classifier, in the order ampliseq 2.x chose them
sintax_file <- find_one("sintax", "^ASV_tax_sintax\\..*(?<!\\.raw)\\.tsv$")
dada2_file <- find_one("assignsh", "^ASV_tax_species_SH.*\\.tsv$")
if (is.na(dada2_file)) dada2_file <- find_one("dada2", "^ASV_tax_species\\..*\\.tsv$")
if (is.na(dada2_file)) dada2_file <- find_one("dada2", "^ASV_tax\\.(?!consolidated).*\\.tsv$")
if (!is.na(sintax_file) && !is.na(dada2_file)) {
  stop("Both SINTAX and DADA2 taxonomy tables found; keep only one in ", results_dir)
}
if (!is.na(sintax_file)) {
  tax_file <- sintax_file
  method <- "sintax"
} else if (!is.na(dada2_file)) {
  tax_file <- dada2_file
  method <- "dada2"
} else {
  stop("No DADA2 or SINTAX taxonomy table found in ", results_dir)
}

# Reference database as ampliseq describes it, from the dbversion entry in
# ref_taxonomy.<db>.txt, e.g. 'COIDB 221216 (https://doi.org/...)'
ref_file <- find_one(method, "^ref_taxonomy.*\\.txt$")
if (is.na(ref_file)) stop("No ref_taxonomy.*.txt found in ", file.path(results_dir, method))
ref_text <- paste(readLines(ref_file, warn = FALSE), collapse = " ")
db_version <- regmatches(ref_text, regexpr("(?<=dbversion:).*?(?=, [a-z_]+:|\\]$)", ref_text, perl = TRUE))
if (length(db_version) != 1 || trimws(db_version) == "") {
  stop("No dbversion found in ", ref_file)
}
db_version <- trimws(db_version)

taxonomy <- fread(tax_file, sep = "\t", colClasses = "character", na.strings = c("", "NA"))

# Barrnap e-values; ASVs without a prediction get NA
barrnap_file <- file.path(results_dir, "barrnap", "summary.tsv")
if (file.exists(barrnap_file)) {
  barrnap <- fread(barrnap_file, sep = "\t", colClasses = "character", na.strings = c("", "NA"))
  barrnap <- unique(barrnap, by = "ASV_ID")
  # Keeps the row order of the taxonomy table
  taxonomy <- barrnap[taxonomy, on = "ASV_ID"]
}

# Column value, or empty strings if the database has no such rank
col_or_empty <- function(name) {
  if (name %in% names(taxonomy)) fifelse(is.na(taxonomy[[name]]), "", taxonomy[[name]]) else rep("", nrow(taxonomy))
}
first_col <- function(names) {
  for (name in names) if (name %in% names(taxonomy)) return(col_or_empty(name))
  rep("", nrow(taxonomy))
}
underscore <- function(x) gsub(" ", "_", x, fixed = TRUE)
blank <- function(x) is.na(x) | x == ""

domain <- sub("^Reversed:_", "", underscore(col_or_empty("Domain")))
# ampliseq 3.x names the top rank Domain for databases with domains only
# (e.g. SBDI-GTDB, SILVA); 2.x repeated it as Kingdom
kingdom <- underscore(first_col(c("Kingdom", "Supergroup")))
kingdom <- fifelse(kingdom == "" & !"Kingdom" %in% names(taxonomy), domain, kingdom)
phylum <- underscore(first_col(c("Phylum", "Division")))
class <- underscore(col_or_empty("Class"))
order <- underscore(col_or_empty("Order"))
family <- underscore(col_or_empty("Family"))
genus <- underscore(col_or_empty("Genus"))
species <- underscore(col_or_empty("Species"))
species_exact <- underscore(col_or_empty("Species_exact"))
otu <- underscore(first_col(c("SH", "BOLD_bin")))
confidence <- col_or_empty("confidence")

# Epithets: exact species if found, without the genus name; 'sp.' and the
# like are no epithets; a second word becomes the infraspecific epithet
epithet <- fifelse(species_exact != "", species_exact, species)
genus_prefix <- paste0("^", gsub("([.|()\\^{}+$*?\\[\\]\\\\])", "\\\\\\1", genus), "[_[:space:]]")
epithet <- fifelse(genus != "", mapply(sub, genus_prefix, "", epithet, USE.NAMES = FALSE), epithet)
epithet <- fifelse(grepl("^[sS]p{1,2}.?$", epithet), "", epithet)
# As in ampliseq 2.x, scientificName uses the epithet before it is split
full_epithet <- epithet
infra <- fifelse(grepl("[_[:space:]]", epithet), sub("^[^_[:space:]]*[_[:space:]]", "", epithet), "")
epithet <- fifelse(infra != "", sub("[_[:space:]].*$", "", epithet), epithet)

lowest <- function(...) {
  ranks <- list(...)
  out <- rep(NA_character_, nrow(taxonomy))
  for (r in ranks) out <- fifelse(is.na(out) & r != "", r, out)
  out
}
scientific_name <- lowest(
  otu, fifelse(full_epithet != "", paste(genus, full_epithet), ""),
  genus, family, order, class, phylum, kingdom
)
scientific_name[is.na(scientific_name)] <- "Unassigned"
taxon_rank <- fcase(
  otu != "", "unranked",
  full_epithet != "", "species",
  genus != "", "genus",
  family != "", "family",
  order != "", "order",
  class != "", "class",
  phylum != "", "phylum",
  default = "kingdom"
)

cut_its_text <- if (cut_its != "") paste0(" cut_its:", cut_its) else ""
algorithm_base <- paste0("Ampliseq ", wf_version, " (https://nf-co.re/ampliseq) ")
annotation_algorithm <- paste0(algorithm_base, fcase(
  rep(method == "sintax", nrow(taxonomy)), "VSEARCH:sintax",
  otu != "", "addsh",
  species_exact != "", "DADA2:assignTaxonomy:addSpecies",
  default = "DADA2:assignTaxonomy"
), cut_its_text)

annotation <- data.table(
  asv_id_alias = taxonomy$ASV_ID,
  asv_sequence = taxonomy$sequence,
  scientificName = scientific_name,
  taxonRank = taxon_rank,
  kingdom = fifelse(kingdom == "", "Unassigned", kingdom),
  phylum = phylum,
  class = class,
  order = order,
  family = family,
  genus = genus,
  specificEpithet = epithet,
  infraspecificEpithet = infra,
  otu = otu,
  # As numbers, like ampliseq 2.x wrote them (1.00 -> 1)
  annotation_confidence = fifelse(confidence == "", "0", as.character(as.numeric(confidence))),
  date_identified = as.character(Sys.Date()),
  reference_db = db_version,
  annotation_algorithm = annotation_algorithm,
  identification_references = "https://docs.biodiversitydata.se/analyse-data/molecular-tools/#taxonomy-annotation",
  taxon_remarks = fifelse(domain != "", paste0("Domain = '", domain, "'"), "")
)
barrnap_cols <- intersect(c("arc_eval", "bac_eval", "euk_eval", "mito_eval", "eval_method"), names(taxonomy))
if (length(barrnap_cols) > 0) {
  annotation <- cbind(annotation, taxonomy[, ..barrnap_cols])
}

fwrite(annotation, out_file, sep = "\t", na = "", quote = FALSE)
message("Wrote ", out_file, " (", nrow(annotation), " ASVs; ", method, ", ", db_version, ")")
