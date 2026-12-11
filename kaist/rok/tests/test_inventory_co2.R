# Test of kaist/rok/modules/inventory_co2.R against the reference implementation.
# usage (repo root): Rscript kaist/rok/tests/test_inventory_co2.R <dir with query csv files> <reference variables csv>
#   query files: co2_tech.csv, co2_sector_nobio.csv, co2_resource.csv, inputs_tech.csv, co2_seq_tech.csv (rgcam columns)
#   reference:   variable, year, value (Mt CO2) of the same run, one scenario
args <- commandArgs(trailingOnly = TRUE)
stopifnot(length(args) == 2)
source(file.path(getwd(), "kaist/rok/modules/inventory_co2.R"))
rd <- function(f) utils::read.csv(file.path(args[1], f), stringsAsFactors = FALSE, check.names = FALSE)
m <- utils::read.csv(file.path(getwd(), "inst/extdata/mappings/GCAM9.1/CO2_tech_map.csv"), comment.char = "#", stringsAsFactors = FALSE, check.names = FALSE)
vc <- grep("^var", names(m), value = TRUE)
stock <- do.call(rbind, lapply(vc, function(v) data.frame(sector = m$sector, subsector = m$subsector, technology = m$technology, var = m[[v]], stringsAsFactors = FALSE)))
stock <- stock[!is.na(stock$var) & nzchar(stock$var), ]
res <- rok_co2_variables(rd("co2_tech.csv"), rd("co2_sector_nobio.csv"), rd("co2_resource.csv"), rd("inputs_tech.csv"), rd("co2_seq_tech.csv"),
                         stock_map = stock, tables = rok_read_tables())
ref <- utils::read.csv(args[2], stringsAsFactors = FALSE, check.names = FALSE)
j <- merge(res[, c("var", "year", "value")], ref, by.x = c("var", "year"), by.y = c("variable", "year"), all = TRUE, suffixes = c(".r", ".ref"))
j <- j[j$year %in% unique(ref$year), ]
j$value.r[is.na(j$value.r)] <- 0; j$value.ref[is.na(j$value.ref)] <- 0
d <- max(abs(j$value.r - j$value.ref))
cat(sprintf("%d variable-years compared, largest difference %.2e Mt CO2\n", nrow(j), d))
um <- attr(res, "unmapped")
cat("technologies without a map row:", if (is.null(um)) 0 else nrow(unique(um[, c("sector", "subsector", "technology")])), "\n")
stopifnot(d < 1e-6)
cat("test passed\n")
