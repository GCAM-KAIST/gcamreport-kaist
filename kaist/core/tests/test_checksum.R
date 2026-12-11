# Test of kaist/core/checksum.R on a made-up report.
# usage (repo root): Rscript kaist/core/tests/test_checksum.R
source(file.path(getwd(), "kaist/core/checksum.R"))
row <- function(v, u, a, b) data.frame(Model = "M", Scenario = "S", Region = "R", Variable = v, Unit = u, `2020` = a, `2030` = b,
                                       check.names = FALSE, stringsAsFactors = FALSE)
ej <- "EJ/yr"; ce <- "Mt CO2-equiv/yr"
report <- rbind(
  row("Final Energy", ej, 10, 12),
  row("Final Energy|Electricity", ej, 4, 5), row("Final Energy|Liquids", ej, 6, 7),
  row("Final Energy|Industry", ej, 5, 6), row("Final Energy|Transportation", ej, 4, 4),
  row("Secondary Energy|Electricity", ej, 5, 6),
  row("Secondary Energy|Electricity|Coal", ej, 2, 2), row("Secondary Energy|Electricity|Gas", ej, 2, 3),
  row("Secondary Energy|Electricity|Solar", ej, 1, 1.5), row("Secondary Energy|Electricity|Fossil", ej, 4, 5),
  row("Price|Final Energy|Electricity", "US$2010/GJ", 20, 30), row("Price|Final Energy|Electricity|Industry", "US$2010/GJ", 15, 25),
  row("Emissions|CO2", "Mt CO2/yr", 100, 100), row("Emissions|CH4", "Mt CH4/yr", 1, 1), row("Emissions|N2O", "kt N2O/yr", 10, 10),
  row("Emissions|F-Gases", ce, 5, 5), row("Emissions|Kyoto Gases", ce, 100 + 28 + 2.65 + 5, 120))
long <- cs_long(report)
tr <- cs_relations(long$Variable, cs_read_rules())
ky <- cs_kyoto_relations(long$Variable)
meta <- rbind(tr$meta, ky$meta); rel <- rbind(tr$rel, ky$rel)
vals <- cs_values(long, meta, rel)
maps <- list(final_energy_map = data.frame(
  key = c("industry / elect", "industry / elect", "trn / liquids", "trn / liquids", "other / liquids"),
  var = c("Final Energy|Industry", "Final Energy", "Final Energy|Transportation", "Final Energy", "Final Energy"), stringsAsFactors = FALSE))
s <- cs_summary(vals, meta, rel, maps)
other <- function(ch, y) vals$other[vals$check == ch & vals$year == y]
status <- function(ch) s$status[s$check == ch]
stopifnot(
  abs(other("Final Energy [carrier]", "2030")) < 1e-12, status("Final Energy [carrier]") == "ok",
  abs(other("Final Energy [sector]", "2020") - 1) < 1e-12, abs(other("Final Energy [sector]", "2030") - 2) < 1e-12,
  status("Final Energy [sector]") == "other > 0", grepl("other / liquids", s$what_other_is[s$check == "Final Energy [sector]"]),
  abs(other("Secondary Energy|Electricity [fuel]", "2030") + 0.5) < 1e-12, status("Secondary Energy|Electricity [fuel]") == "other < 0",
  status("Secondary Energy|Electricity|Fossil = Coal + Gas") == "ok",
  !any(grepl("^Price", s$check)),
  abs(other("Emissions|Kyoto Gases [gases]", "2020")) < 1e-9, abs(other("Emissions|Kyoto Gases [gases]", "2030") + 15.65) < 1e-9)
cat("test passed\n")
