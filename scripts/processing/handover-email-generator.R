# Drafts the handover email (draft_handover_email.eml) to the data provider:
# IPT login and metadata, the data-sharing agreement, and the changes made to
# the provider's data (from output/changes.txt, if any). Run it from the dataset
# folder once the dataset is imported and the IPT resource is set up:
#   source("<path-to-mol-mod>/scripts/processing/handover-email-generator.R")
# Uses the dataset object from asv-input-processing.R if present, else the
# dataset sheet of output/<datasetID>-adm.xlsx.
# Fill in the IPT password (%pwd%), or replace that line if the provider already
# has an IPT account, attach the agreement and send.
#
# Sender details are read from environment variables (e.g. set in ~/.Renviron),
# so that no personal data is stored in the repo:
#   MOLMOD_SENDER_NAME   name used in the signature (required)
#   MOLMOD_SENDER_EMAIL  sender address (required)

# IPT instance used for resource and metadata links
ipt_base_url <- "https://www.gbif.se/ipt"

# Folder of this script (and of the template) when sourced (innermost
# source() call), else the working directory
script_dir <- local({
  dir <- "."
  for (i in rev(seq_len(sys.nframe()))) {
    f <- sys.frame(i)$ofile
    if (!is.null(f)) {
      dir <- dirname(f)
      break
    }
  }
  dir
})

html_escape <- function(x) {
  x <- gsub("&", "&amp;", x, fixed = TRUE)
  x <- gsub("<", "&lt;", x, fixed = TRUE)
  gsub(">", "&gt;", x, fixed = TRUE)
}

# List items from the lines of output/changes.txt ("- Sheet, field: 'old' ->
# 'new' (n rows). Reason"), with the field in italics
changes_items <- function(file = "output/changes.txt") {
  if (!file.exists(file)) {
    return(character())
  }
  lines <- sub("^- ", "", readLines(file, encoding = "UTF-8"))
  lines <- html_escape(lines[lines != ""])
  lines <- sub("^([^,]+), ([^:]+):", "\\1, <i>\\2</i>:", lines)
  lines <- gsub(" -&gt; ", " &rarr; ", lines, fixed = TRUE)
  sprintf("        <li>%s</li>", lines)
}

generate_handover_email <- function(dataset, template_file = file.path(script_dir, "handover-email-template.html")) {
  sender_name <- Sys.getenv("MOLMOD_SENDER_NAME")
  sender <- Sys.getenv("MOLMOD_SENDER_EMAIL")
  if (sender_name == "" || sender == "") {
    stop("Set environment variables MOLMOD_SENDER_NAME and MOLMOD_SENDER_EMAIL (e.g. in ~/.Renviron)")
  }

  filename <- dataset$filename
  provider_email <- sub("_.*", "", filename)
  date_time <- regmatches(filename, regexpr("_[0-9]{6}-[0-9]{6}", filename))
  date_time <- sub("_", "", date_time)
  orig_name <- sub(".*_[0-9]{6}-[0-9]{6}_", "", filename)

  items <- changes_items()
  changes_section <- if (length(items) == 0) "" else paste0(
    "    <p>Before importing the dataset, we made the following changes, to correct or harmonise\n",
    "    some values:</p>\n\n    <ul>\n", paste(items, collapse = "\n"), "\n    </ul>\n\n",
    "    <p>Please reply to this email if you disagree with any of these changes, or if the values\n",
    "    should rather be corrected at the source (e.g. in ENA).</p>\n\n"
  )

  replacements <- list(
    "%dataset-file%" = orig_name,
    "%date-time%" = date_time,
    "%provider-email%" = provider_email,
    "%resource-link%" = paste0(ipt_base_url, "/manage/resource.do?r=", tolower(dataset$datasetID)),
    "%metadata-link%" = paste0(ipt_base_url, "/manage/resource.do?r=", tolower(dataset$datasetID), "#anchor-metadata"),
    "%changes-section%" = changes_section,
    "%sender-name%" = sender_name
  )
  email_template <- paste(readLines(template_file, encoding = "UTF-8"), collapse = "\n")
  for (i in seq_along(replacements)) {
    email_template <- gsub(names(replacements)[i], replacements[[i]], email_template, fixed = TRUE)
  }
  email_header <- sprintf(
    "From: %s\nTo: %s\nSubject: %s\nContent-Type: text/html; charset=UTF-8\n",
    sender, provider_email, "Your ASV portal submission"
  )
  writeLines(c(email_header, email_template), "draft_handover_email.eml", useBytes = TRUE)
  message("Wrote draft_handover_email.eml (", length(items), " change(s) listed)")
}

if (!exists("dataset")) {
  dataset <- openxlsx::read.xlsx(Sys.glob("output/*-adm.xlsx")[1], sheet = "dataset")
}
generate_handover_email(dataset)
