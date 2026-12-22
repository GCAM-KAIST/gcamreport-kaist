################################################################################
# GCAM-ROK: the national inventory (GIR summary workbook, 2006 IPCC Guidelines)
#
# The workbook has one sheet per gas (온실가스, CO2, CH4, ...), the years in row
# 4 and one row per category, kt CO2-eq. A category is found by a path of
# labels from the top of the sheet (data/inventory_rows.csv): each label is
# looked for below the row of the label before it, compared without spaces
# (GIR changes the spacing between editions), and a row matches a label that
# starts with it. A path that is not found stops the script.
################################################################################

rok_nospace <- function(x) gsub("[\\s\\x{00A0}\\x{3000}]", "", x, perl = TRUE)

rok_inventory_sheet <- function(xlsx, sheet) {
  # the range starts at A1: without it readxl drops empty leading rows and columns and the positions shift
  x <- as.data.frame(readxl::read_excel(xlsx, sheet = sheet, col_names = FALSE, col_types = "text", .name_repair = "minimal",
                                        range = readxl::cell_limits(c(1, 1), c(NA, NA))), stringsAsFactors = FALSE)
  head <- suppressWarnings(as.integer(as.numeric(unlist(x[4, ]))))
  cols <- which(!is.na(head) & head > 1900 & head < 2200)
  if (length(cols) == 0) stop("inventory workbook, sheet ", sheet, ": no years in row 4", call. = FALSE)
  body <- x[-(1:4), , drop = FALSE]
  lab <- ifelse(!is.na(body[[2]]), body[[2]], body[[1]])
  list(label = rok_nospace(ifelse(is.na(lab), "", lab)), years = head[cols],
       value = suppressWarnings(matrix(as.numeric(unlist(body[, cols])), nrow = nrow(body))))
}

rok_inventory_row <- function(sh, path, what) {
  i <- 1
  for (el in rok_nospace(strsplit(path, ">", fixed = TRUE)[[1]])) {
    hit <- which(startsWith(sh$label, el) & seq_along(sh$label) >= i)
    if (length(hit) == 0) stop("inventory workbook: row not found for ", what, " (", path, ")", call. = FALSE)
    i <- hit[1] + 1
  }
  v <- sh$value[i - 1, ]
  v[is.na(v)] <- 0
  v / 1000
}

# Data frame (gas, inventory_code, year, value in Mt CO2-eq) for the rows of data/inventory_rows.csv.
rok_inventory_table <- function(xlsx, rows) {
  sheets <- list(); out <- list()
  for (n in seq_len(nrow(rows))) {
    s <- rows$sheet[n]; what <- paste(rows$gas[n], rows$inventory_code[n])
    if (is.null(sheets[[s]])) sheets[[s]] <- rok_inventory_sheet(xlsx, s)
    v <- rok_inventory_row(sheets[[s]], rows$path[n], what)
    if (!is.na(rows$minus_path[n]) && nzchar(rows$minus_path[n])) {
      for (mp in trimws(strsplit(rows$minus_path[n], ";", fixed = TRUE)[[1]])) v <- v - rok_inventory_row(sheets[[s]], mp, what)
    }
    out[[n]] <- data.frame(gas = rows$gas[n], inventory_code = rows$inventory_code[n], year = sheets[[s]]$years, value = v, stringsAsFactors = FALSE)
  }
  do.call(rbind, out)
}
