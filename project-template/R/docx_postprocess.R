# docx_postprocess.R — clean up the Word files Quarto produces.
#
# Quarto wraps every cross-referenced figure and table in a borderless one-cell layout table.
# Word draws its gridlines dashed and shows a table move handle, and LibreOffice may linearise
# the inner cells. A Lua filter cannot remove the wrapper, even at `post-quarto`, because the
# Word writer creates it after the filters run. The functions here therefore edit
# word/document.xml directly: a .docx is a zip archive, so the file is unzipped, the XML is
# edited with xml2, and the archive is rebuilt.
#
# - `unwrap_float_tables()` moves each wrapper's content into the document body and deletes
#   the wrapper. Captions, bookmarks and cross-references are kept.
# - `fit_table_columns()` sets data-table column widths from the cell text, fitted to the
#   text width of the table's section.
# - `docx_tidy()` does both in one pass; it is what `Rscript docx_postprocess.R <file.docx>`
#   runs.
# - `unwrap_hyperlinks()` and `unnumber_headings()` are optional fixes for print or
#   submission copies.
# - `update_fields_on_open()` is optional: Word then refreshes fields such as the table of
#   contents when the file is opened.
#
# One implementation, two copies: wise-writing's project-template/R/docx_postprocess.R is the
# source, and skills/quarto-reporting/scripts/docx_postprocess.R must stay byte-identical
# (config/validate-skills.R checks this).
#
# Requires: xml2, zip. Both are optional packages — call ensure_packages("xml2", "zip")
# before sourcing this file in a scaffolded project.

#' Check that the packages needed to edit a .docx are installed
#'
#' @keywords internal
.docx_require <- function() {
  for (p in c("xml2", "zip")) {
    if (!requireNamespace(p, quietly = TRUE)) {
      stop("Package '", p, "' is required. Run ensure_packages(\"", p, "\").", call. = FALSE)
    }
  }
  invisible(TRUE)
}

#' Open a .docx for editing
#'
#' @param path Path to the .docx file.
#' @return A list with the extraction directory, the parsed document XML, its namespaces,
#'   and the path to word/document.xml.
#' @keywords internal
.docx_open <- function(path) {
  .docx_require()
  if (!file.exists(path)) stop("No such file: ", path, call. = FALSE)
  dir <- tempfile("docx-")
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  zip::unzip(path, exdir = dir)

  xml_path <- file.path(dir, "word", "document.xml")
  if (!file.exists(xml_path)) {
    unlink(dir, recursive = TRUE, force = TRUE)
    stop("Not a Word document, or the archive is damaged: ", path, call. = FALSE)
  }
  doc <- xml2::read_xml(xml_path)
  list(dir = dir, doc = doc, ns = xml2::xml_ns(doc), xml_path = xml_path)
}

#' Write an edited .docx back out
#'
#' Rebuilds the archive with `[Content_Types].xml` first, as in Word's own files, beside the
#' destination, and replaces the destination only once the new archive has been written and
#' re-read successfully, so a failure never leaves the user without their document.
#'
#' @param handle The list returned by `.docx_open()`.
#' @param path Destination path.
#' @keywords internal
.docx_write <- function(handle, path) {
  on.exit(unlink(handle$dir, recursive = TRUE, force = TRUE), add = TRUE)
  xml2::write_xml(handle$doc, handle$xml_path)

  # The destination may not exist yet, and normalizePath() leaves a non-existent path
  # relative, so the absolute form is built from the directory, which does exist.
  path <- file.path(normalizePath(dirname(path), winslash = "/", mustWork = TRUE),
                    basename(path))
  tmp <- paste0(path, ".tmp")
  files <- list.files(handle$dir, all.files = TRUE, recursive = TRUE, no.. = TRUE)
  files <- c("[Content_Types].xml", setdiff(files, "[Content_Types].xml"))
  zip::zip(tmp, files = files, root = handle$dir)

  # A .docx that will not open gives no useful error, so confirm the archive re-reads
  # before the original is replaced.
  check_dir <- tempfile("docx-verify-")
  on.exit(unlink(check_dir, recursive = TRUE, force = TRUE), add = TRUE)
  check <- tryCatch(
    {
      zip::unzip(tmp, files = "word/document.xml", exdir = check_dir)
      xml2::read_xml(file.path(check_dir, "word", "document.xml"))
      TRUE
    },
    error = function(e) FALSE
  )
  if (!isTRUE(check)) {
    unlink(tmp)
    stop("Post-processing produced an unreadable .docx; the original is unchanged.",
         call. = FALSE)
  }

  # file.rename() fails across filesystems, which happens whenever tempdir() is on a
  # different volume than the project.
  if (!file.rename(tmp, path)) {
    file.copy(tmp, path, overwrite = TRUE)
    unlink(tmp)
  }
  invisible(path)
}

#' Move the contents of a one-cell wrapper table into the document body
#'
#' @param wrapper A `w:tbl` node.
#' @param ns Document namespaces.
#' @keywords internal
.unwrap <- function(wrapper, ns) {
  cell <- xml2::xml_find_first(wrapper, "./w:tr[1]/w:tc[1]", ns = ns)
  if (inherits(cell, "xml_missing")) return(invisible(FALSE))
  # tcPr is the cell's own formatting and has no meaning outside a table.
  children <- xml2::xml_find_all(cell, "*[not(self::w:tcPr)]", ns = ns)
  for (child in children) {
    xml2::xml_add_sibling(wrapper, child, .where = "before", .copy = TRUE)
  }
  xml2::xml_remove(wrapper)
  invisible(TRUE)
}

#' Unwrap the float tables of an open document
#'
#' A float wrapper is an outermost one-row, one-cell table. It holds a nested table for a
#' table float and a drawing for a figure float. The rule is structural, so it works for any
#' document language; `figure_prefixes` optionally also requires the caption text.
#'
#' @param h The list returned by `.docx_open()`.
#' @inheritParams unwrap_float_tables
#' @return A named integer vector with the numbers of table and figure floats unwrapped.
#' @keywords internal
.unwrap_floats <- function(h, figures = TRUE, tables = TRUE, figure_prefixes = NULL) {
  one_cell <- paste0("//w:tbl[not(ancestor::w:tbl)][count(w:tblGrid/w:gridCol) <= 1]",
                     "[count(w:tr) = 1][count(w:tr/w:tc) = 1]")
  n <- c(tables = 0L, figures = 0L)

  if (isTRUE(tables)) {
    wrappers <- xml2::xml_find_all(h$doc, paste0(one_cell, "[.//w:tbl]"), ns = h$ns)
    for (w in wrappers) if (isTRUE(.unwrap(w, h$ns))) n[["tables"]] <- n[["tables"]] + 1L
  }

  if (isTRUE(figures)) {
    caption <- if (length(figure_prefixes)) {
      paste0("[.//w:t[", paste0("starts-with(normalize-space(.), '", figure_prefixes, "')",
                                collapse = " or "), "]]")
    } else {
      ""
    }
    wrappers <- xml2::xml_find_all(
      h$doc, paste0(one_cell, "[.//w:drawing][not(.//w:tbl)]", caption), ns = h$ns
    )
    for (w in wrappers) if (isTRUE(.unwrap(w, h$ns))) n[["figures"]] <- n[["figures"]] + 1L
  }
  n
}

#' Set data-table column widths of an open document from the cell text
#'
#' @param h The list returned by `.docx_open()`.
#' @inheritParams fit_table_columns
#' @return The number of tables resized.
#' @keywords internal
.fit_columns <- function(h, max_chars = 30, min_word_chars = 12, char_twips = 115,
                         pad_twips = 216) {
  doc <- h$doc
  ns <- h$ns
  data_tables <- xml2::xml_find_all(
    doc, "//w:tbl[not(ancestor::w:tbl)][count(w:tblGrid/w:gridCol) > 1]", ns
  )
  n <- 0L

  for (tbl in data_tables) {
    sect <- xml2::xml_find_first(tbl, "following::w:sectPr[1]", ns)
    pg_sz <- xml2::xml_find_first(sect, "w:pgSz", ns)
    mar <- xml2::xml_find_first(sect, "w:pgMar", ns)
    if (inherits(pg_sz, "xml_missing") || inherits(mar, "xml_missing")) next
    text_w <- as.numeric(xml2::xml_attr(pg_sz, "w")) -
      as.numeric(xml2::xml_attr(mar, "left")) -
      as.numeric(xml2::xml_attr(mar, "right"))

    rows <- xml2::xml_find_all(tbl, "w:tr", ns)
    n_col <- length(xml2::xml_find_all(tbl, "w:tblGrid/w:gridCol", ns))
    cell_text <- lapply(rows, function(r) {
      xml2::xml_text(xml2::xml_find_all(r, "w:tc", ns))
    })
    cell_text <- cell_text[lengths(cell_text) == n_col]
    if (!length(cell_text)) next
    cell_text <- do.call(rbind, cell_text)

    full_chars <- apply(nchar(cell_text), 2, max)
    word_chars <- apply(cell_text, 2, function(k) {
      max(nchar(unlist(strsplit(k, "\\s+"))), 1)
    })
    widths <- pmax(pmin(full_chars, max_chars), word_chars) * char_twips + pad_twips
    min_widths <- pmin(word_chars, min_word_chars) * char_twips + pad_twips

    if (sum(widths) > text_w) {
      if (sum(min_widths) < text_w) {
        extra <- widths - min_widths
        widths <- min_widths + extra * (text_w - sum(min_widths)) / sum(extra)
      } else {
        widths <- min_widths * text_w / sum(min_widths)
      }
    }
    widths <- round(widths)

    grid_cols <- xml2::xml_find_all(tbl, "w:tblGrid/w:gridCol", ns)
    xml2::xml_set_attr(grid_cols, "w:w", widths)

    for (r in rows) {
      cells <- xml2::xml_find_all(r, "w:tc", ns)
      if (length(cells) != n_col) next
      for (j in seq_along(cells)) {
        tc_pr <- xml2::xml_find_first(cells[[j]], "w:tcPr", ns)
        if (inherits(tc_pr, "xml_missing")) {
          xml2::xml_add_child(cells[[j]], "w:tcPr", .where = 0)
          tc_pr <- xml2::xml_find_first(cells[[j]], "w:tcPr", ns)
        }
        xml2::xml_remove(xml2::xml_find_all(tc_pr, "w:tcW", ns))
        xml2::xml_add_child(tc_pr, "w:tcW", "w:w" = widths[j], "w:type" = "dxa",
                            .where = 0)
      }
    }

    tbl_pr <- xml2::xml_find_first(tbl, "w:tblPr", ns)
    xml2::xml_remove(xml2::xml_find_all(tbl_pr, "w:tblW|w:tblLayout", ns))
    xml2::xml_add_child(tbl_pr, "w:tblW", "w:w" = sum(widths), "w:type" = "dxa",
                        .where = 1)
    n <- n + 1L
  }
  n
}

#' Remove Quarto's float wrappers from a Word document
#'
#' Unwraps the one-cell tables Quarto puts around cross-referenced tables and figures, so
#' that both sit inline in the document body as Word's own constructs. The image stays an
#' ordinary inline drawing, which is what Word produces for an inserted figure, and the
#' caption paragraph and its bookmark are preserved.
#'
#' @param input Path to the rendered .docx.
#' @param output Path to write to. Defaults to `input`, editing in place.
#' @param figures Unwrap figure floats? Defaults to TRUE.
#' @param tables Unwrap table floats? Defaults to TRUE.
#' @param figure_prefixes Optional caption prefixes (`crossref: fig-prefix`) that a figure
#'   wrapper must also contain, for example `c("Figure", "Figur")`. NULL, the default,
#'   unwraps every one-cell table that holds a drawing.
#' @return The output path, invisibly.
#' @examples
#' \dontrun{
#' unwrap_float_tables("docs/manuscript/manuscript.docx")
#' }
unwrap_float_tables <- function(input, output = input, figures = TRUE, tables = TRUE,
                                figure_prefixes = NULL) {
  h <- .docx_open(input)
  n <- .unwrap_floats(h, figures = figures, tables = tables,
                      figure_prefixes = figure_prefixes)
  .docx_write(h, output)
  message(
    "Unwrapped ", n[["tables"]], " table float", if (n[["tables"]] == 1L) "" else "s",
    " and ", n[["figures"]], " figure float", if (n[["figures"]] == 1L) "" else "s",
    " in ", basename(output)
  )
  invisible(output)
}

#' Set data-table column widths from the cell text
#'
#' Each column gets the width of its longest cell, capped at `max_chars` and never narrower
#' than its longest word. A table wider than the text width of its section (read from the
#' following `w:sectPr`, so portrait and landscape sections both work) shrinks only the
#' width above the longest word, down to `min_word_chars` per column so long code strings
#' can break.
#'
#' @inheritParams unwrap_float_tables
#' @param max_chars Maximum natural column width in characters.
#' @param min_word_chars Narrowest a column may become, in characters.
#' @param char_twips Width of one character in twips (about 115 for 9 pt text).
#' @param pad_twips Cell padding in twips.
#' @return The output path, invisibly.
fit_table_columns <- function(input, output = input, max_chars = 30, min_word_chars = 12,
                              char_twips = 115, pad_twips = 216) {
  h <- .docx_open(input)
  n <- .fit_columns(h, max_chars = max_chars, min_word_chars = min_word_chars,
                    char_twips = char_twips, pad_twips = pad_twips)
  .docx_write(h, output)
  message("Fitted the columns of ", n, " table", if (n == 1L) "" else "s", " in ",
          basename(output))
  invisible(output)
}

#' Tidy the figure and table layout of a Quarto Word file
#'
#' Unwraps the float tables and, unless `fit_columns = FALSE`, fits the data-table column
#' widths, in one pass. The file is edited in place.
#'
#' @param path Path to the .docx file. The file is overwritten.
#' @param fit_columns Logical. Set column widths from the cell text?
#' @inheritParams fit_table_columns
#' @return The number of layout tables removed, invisibly.
docx_tidy <- function(path, fit_columns = TRUE, max_chars = 30, min_word_chars = 12,
                      char_twips = 115, pad_twips = 216) {
  h <- .docx_open(path)
  n <- .unwrap_floats(h)
  if (isTRUE(fit_columns)) {
    .fit_columns(h, max_chars = max_chars, min_word_chars = min_word_chars,
                 char_twips = char_twips, pad_twips = pad_twips)
  }
  .docx_write(h, path)
  invisible(sum(n))
}

#' Unwrap Word hyperlinks
#'
#' LibreOffice renders Quarto's `w:hyperlink` elements with a spurious trailing character.
#' Replacing each hyperlink with its own children keeps the visible text and drops the
#' element. The link stops being clickable, so use this only for a document that is going
#' to print or to a submission system that flattens links anyway.
#'
#' @inheritParams unwrap_float_tables
#' @return The output path, invisibly.
unwrap_hyperlinks <- function(input, output = input) {
  h <- .docx_open(input)
  links <- xml2::xml_find_all(h$doc, "//w:hyperlink", ns = h$ns)
  for (link in links) {
    for (child in xml2::xml_children(link)) {
      xml2::xml_add_sibling(link, child, .where = "before", .copy = TRUE)
    }
    xml2::xml_remove(link)
  }
  .docx_write(h, output)
  message("Unwrapped ", length(links), " hyperlinks in ", basename(output))
  invisible(output)
}

#' Stop the template's automatic numbering on named headings
#'
#' A Word reference document that numbers headings will also number "Summary" and
#' "References". Setting `numId` to 0 on those paragraphs opts them out.
#'
#' @inheritParams unwrap_float_tables
#' @param headings Character vector of heading texts to unnumber.
#' @return The output path, invisibly.
unnumber_headings <- function(input, output = input, headings = c("Summary", "References")) {
  h <- .docx_open(input)
  n <- 0L
  for (heading in headings) {
    nodes <- xml2::xml_find_all(
      h$doc,
      sprintf("//w:body/w:p[.//w:t[normalize-space(.) = '%s']]", heading),
      ns = h$ns
    )
    for (node in nodes) {
      numid <- xml2::xml_find_first(node, ".//w:numPr/w:numId", ns = h$ns)
      if (!inherits(numid, "xml_missing")) {
        xml2::xml_set_attr(numid, "w:val", "0")
        n <- n + 1L
      }
    }
  }
  .docx_write(h, output)
  message("Unnumbered ", n, " heading", if (n == 1L) "" else "s", " in ", basename(output))
  invisible(output)
}

#' Ask Word to update fields when the document is opened
#'
#' Sets `w:updateFields` in word/settings.xml, so Word refreshes the table of contents, page
#' references and other fields on opening. Word asks the reader to confirm the update, and
#' LibreOffice ignores the setting.
#'
#' @inheritParams unwrap_float_tables
#' @return The output path, invisibly.
update_fields_on_open <- function(input, output = input) {
  h <- .docx_open(input)
  settings_path <- file.path(h$dir, "word", "settings.xml")
  if (!file.exists(settings_path)) {
    unlink(h$dir, recursive = TRUE, force = TRUE)
    stop("No word/settings.xml in ", input, call. = FALSE)
  }
  settings <- xml2::read_xml(settings_path)
  ns <- xml2::xml_ns(settings)
  xml2::xml_remove(xml2::xml_find_all(settings, "w:updateFields", ns))
  # Word rejects settings out of schema order: updateFields comes before these elements.
  later <- c("hdrShapeDefaults", "footnotePr", "endnotePr", "compat", "docVars", "rsids",
             "mathPr", "attachedSchema", "themeFontLang", "clrSchemeMapping",
             "doNotIncludeSubdocsInStats", "doNotAutoCompressPictures", "forceUpgrade",
             "captions", "readModeInkLockDown", "smartTagType", "schemaLibrary",
             "shapeDefaults", "doNotEmbedSmartTags", "decimalSymbol", "listSeparator")
  children <- xml2::xml_children(settings)
  first_later <- which(xml2::xml_name(children) %in% later)[1]
  if (is.na(first_later)) {
    xml2::xml_add_child(settings, "w:updateFields", "w:val" = "true")
  } else {
    xml2::xml_add_sibling(children[[first_later]], "w:updateFields", "w:val" = "true",
                          .where = "before")
  }
  xml2::write_xml(settings, settings_path)
  .docx_write(h, output)
  message("Word will update fields when ", basename(output), " is opened")
  invisible(output)
}

# Command line: Rscript docx_postprocess.R <file.docx>   (the file is overwritten)
if (sys.nframe() == 0L) {
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) != 1) stop("Usage: Rscript docx_postprocess.R <file.docx>")
  n <- docx_tidy(args[1])
  message("Removed ", n, " layout tables from ", args[1])
}
