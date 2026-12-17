# Compares the provider's taxonomy (Taxonomy sheet) with our annotation, as a
# plausibility check of the annotation run. Nothing is changed: the summary is
# printed and written to output/taxonomy-check.txt for you to review.
# Large disagreements at high ranks, or many ASVs that the provider assigned
# but we did not, may point to a wrong marker, reference database or settings.
#
# Usage (section 16 of asv-input-processing.R):
#   check_taxonomy(taxonomy_dt, annotation)

library(data.table)

check_taxonomy <- function(provider, annotation,
                           ranks = c("kingdom", "phylum", "class", "order",
                                     "family", "genus"),
                           file = "output/taxonomy-check.txt", n_top = 5) {
  # Empty, placeholder and prefixed values (e.g. 'p__Arthropoda') are
  # normalised so that only real names are compared
  clean <- function(x) {
    x <- trimws(sub("^[a-z]__", "", as.character(x)))
    x[grepl("^(|na|nan|none|unassigned|unclassified|unknown|no[-_ ]?match)$",
            x, ignore.case = TRUE)] <- NA_character_
    x
  }
  ranks <- intersect(ranks, intersect(names(provider), names(annotation)))
  p <- provider[, c("asv_id_alias", ranks), with = FALSE]
  a <- annotation[, c("asv_id_alias", ranks), with = FALSE]
  p[, (ranks) := lapply(.SD, clean), .SDcols = ranks]
  a[, (ranks) := lapply(.SD, clean), .SDcols = ranks]
  m <- merge(p, a, by = "asv_id_alias", suffixes = c(".p", ".a"))

  lines <- sprintf("Provider taxonomy vs our annotation (%d ASVs)", nrow(m))
  if (all(is.na(unlist(p[, ranks, with = FALSE])))) {
    lines <- c(lines, "The provider gave no taxonomy; nothing to compare.")
  } else {
    lines <- c(lines, "",
               sprintf("%-8s %8s %8s %8s %8s", "rank", "both", "agree",
                       "provider", "ours"),
               sprintf("%-8s %8s %8s %8s %8s", "", "assigned", "", "only", "only"))
    disagree <- list()
    for (r in ranks) {
      pv <- m[[paste0(r, ".p")]]
      av <- m[[paste0(r, ".a")]]
      both <- !is.na(pv) & !is.na(av)
      agree <- if (any(both)) sprintf("%.1f%%", 100 * mean(pv[both] == av[both])) else "-"
      lines <- c(lines, sprintf("%-8s %8d %8s %8d %8d", r, sum(both), agree,
                                sum(!is.na(pv) & is.na(av)),
                                sum(is.na(pv) & !is.na(av))))
      diff <- both & pv != av
      if (any(diff) && length(disagree) < 2) {
        disagree[[r]] <- data.table(provider = pv[diff], ours = av[diff])[
          , .N, by = .(provider, ours)][order(-N)][seq_len(min(.N, n_top))]
      }
    }
    for (r in names(disagree)) {
      d <- disagree[[r]]
      lines <- c(lines, "", sprintf("Most common %s disagreements (provider -> ours):", r),
                 sprintf("  %s -> %s: %d", d$provider, d$ours, d$N))
    }
    # Groups the provider assigned but we left unassigned, at the highest rank
    # where this happens
    for (r in ranks) {
      only_p <- m[!is.na(get(paste0(r, ".p"))) & is.na(get(paste0(r, ".a")))]
      if (nrow(only_p) > 0) {
        top <- only_p[, .N, by = c(paste0(r, ".p"))][order(-N)][seq_len(min(.N, n_top))]
        lines <- c(lines, "", sprintf("Unassigned by us at %s, by provider's %s:", r, r),
                   sprintf("  %s: %d", top[[1]], top$N))
        break
      }
    }
  }
  writeLines(lines, file)
  message(paste(lines, collapse = "\n"))
  invisible(m)
}
