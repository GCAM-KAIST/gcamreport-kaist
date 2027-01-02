# Tests of kaist/core/checksum.R: made-up reports, the groups file against the v9.1 template, and the groups of the
# report that the package's v9.1 test project gives.
# usage (repo root): Rscript kaist/core/tests/test_checksum.R
source(file.path(getwd(), "kaist/core/checksum.R"))

row <- function(v, u, a, b, s = "S", r = "R") {
  data.frame(Model = "M", Scenario = s, Region = r, Variable = v, Unit = u, `2020` = a, `2030` = b,
             check.names = FALSE, stringsAsFactors = FALSE)
}
ej <- "EJ/yr"; ce <- "Mt CO2-equiv/yr"; co2 <- "Mt CO2/yr"; ch4 <- "Mt CH4/yr"; n2o <- "kt N2O/yr"
rules <- cs_read_rules()

# all checks of a made-up report
check <- function(report, version = NULL, gwp = cs_gwp(), maps = NULL) {
  long <- cs_long(report)
  units <- long %>% dplyr::distinct(Variable, Unit)
  tr <- cs_relations(units, rules, cs_read_definitions(version, unique(long$Variable)))
  ky <- cs_kyoto_relations(units, gwp)
  meta <- rbind(tr$meta, ky$meta); rel <- rbind(tr$rel, ky$rel)
  vals <- cs_values(long, meta, rel)
  list(long = long, meta = meta, rel = rel, vals = vals, audit = tr$audit, s = cs_summary(vals, meta, rel, maps, long, gwp))
}
other <- function(x, ch, y, s = "S", r = "R") x$vals$other[x$vals$check == ch & x$vals$year == y & x$vals$Scenario == s & x$vals$Region == r]
cell <- function(x, ch, y, r = "R") x$vals$cell[x$vals$check == ch & x$vals$year == y & x$vals$Region == r]
status <- function(x, ch) x$s$status[x$s$check == ch]
parts <- function(x, ch) sort(sub("^.*\\|", "", x$rel$part[x$rel$check == ch]))
flag <- function(x, child) x$audit$flag[x$audit$child == child]

########## 1. Two splits of one total, an aggregate, prices, the Kyoto top node ##########
maps <- list(final_energy_map = data.frame(
  key = c("industry / elect", "industry / elect", "trn / liquids", "trn / liquids", "other / liquids"),
  var = c("Final Energy|Industry", "Final Energy", "Final Energy|Transportation", "Final Energy", "Final Energy"),
  stringsAsFactors = FALSE))
x <- check(rbind(
  row("Final Energy", ej, 10, 12),
  row("Final Energy|Electricity", ej, 4, 5), row("Final Energy|Liquids", ej, 6, 7),
  row("Final Energy|Industry", ej, 5, 6), row("Final Energy|Transportation", ej, 4, 4),
  row("Secondary Energy|Electricity", ej, 5, 6),
  row("Secondary Energy|Electricity|Coal", ej, 2, 2), row("Secondary Energy|Electricity|Gas", ej, 2, 3),
  row("Secondary Energy|Electricity|Solar", ej, 1, 1.5), row("Secondary Energy|Electricity|Fossil", ej, 4, 5),
  row("Price|Final Energy|Electricity", "US$2010/GJ", 20, 30), row("Price|Final Energy|Electricity|Industry", "US$2010/GJ", 15, 25),
  row("Emissions|CO2", co2, 100, 100), row("Emissions|CH4", ch4, 1, 1), row("Emissions|N2O", n2o, 10, 10),
  row("Emissions|F-Gases", ce, 5, 5), row("Emissions|Kyoto Gases", ce, 100 + 28 + 2.65 + 5, 120)), maps = maps)
stopifnot(
  abs(other(x, "Final Energy [carrier]", "2030")) < 1e-12, status(x, "Final Energy [carrier]") == "ok",
  abs(other(x, "Final Energy [sector]", "2020") - 1) < 1e-12, abs(other(x, "Final Energy [sector]", "2030") - 2) < 1e-12,
  status(x, "Final Energy [sector]") == "other > 0",
  grepl("other / liquids", x$s$what_other_is[x$s$check == "Final Energy [sector]"]),
  abs(other(x, "Secondary Energy|Electricity [fuel]", "2030") + 0.5) < 1e-12, status(x, "Secondary Energy|Electricity [fuel]") == "other < 0",
  status(x, "Secondary Energy|Electricity|Fossil = Coal + Gas") == "ok",
  !any(grepl("^Price", x$s$check)),
  abs(other(x, "Emissions|Kyoto Gases [gases]", "2020")) < 1e-9, abs(other(x, "Emissions|Kyoto Gases [gases]", "2030") + 15.65) < 1e-9)

########## 2. A name takes its group from its siblings ##########
x <- check(rbind(
  row("Final Energy|Transportation", ej, 10, 10),
  row("Final Energy|Transportation|Electricity", ej, 1, 1), row("Final Energy|Transportation|Gases", ej, 1, 1),
  row("Final Energy|Transportation|Liquids", ej, 7, 7), row("Final Energy|Transportation|Other", ej, 1, 1),
  row("Final Energy|Liquids", ej, 10, 10),
  row("Final Energy|Liquids|Biomass", ej, 1, 1), row("Final Energy|Liquids|Coal", ej, 1, 1), row("Final Energy|Liquids|Oil", ej, 6, 6),
  row("Final Energy|Liquids|Hydrogen", ej, 1, 1), row("Final Energy|Liquids|Other", ej, 1, 1),
  row("Capacity|Electricity", "GW", 10, 10),
  row("Capacity|Electricity|Coal", "GW", 4, 4), row("Capacity|Electricity|Gas", "GW", 5, 5), row("Capacity|Electricity|Hydrogen", "GW", 1, 1),
  row("Emissions|CO2|Energy|Supply", co2, 10, 10),
  row("Emissions|CO2|Energy|Supply|Electricity", co2, 6, 6), row("Emissions|CO2|Energy|Supply|Gases", co2, 1, 1),
  row("Emissions|CO2|Energy|Supply|Liquids", co2, 2, 2), row("Emissions|CO2|Energy|Supply|Other", co2, 1, 1),
  row("Emissions|CO2|Other Capture and Removal", co2, -1, -1), row("Emissions|CO2", co2, 9, 9),
  row("Emissions|CO2|Energy", co2, 10, 10),
  row("Final Energy", ej, 12, 12), row("Final Energy|Carbon Management", ej, 2, 2),
  row("Stocks", "million", 3, 3), row("Stocks|Industry", "million", 1, 1), row("Stocks|Coal", "million", 1, 1), row("Stocks|Other", "million", 1, 1)))
stopifnot(
  identical(parts(x, "Final Energy|Transportation [carrier]"), c("Electricity", "Gases", "Liquids", "Other")),
  status(x, "Final Energy|Transportation [carrier]") == "ok",
  identical(parts(x, "Final Energy|Liquids [fuel]"), c("Biomass", "Coal", "Hydrogen", "Oil", "Other")),
  status(x, "Final Energy|Liquids [fuel]") == "ok",
  identical(parts(x, "Capacity|Electricity [fuel]"), c("Coal", "Gas", "Hydrogen")), status(x, "Capacity|Electricity [fuel]") == "ok",
  identical(parts(x, "Emissions|CO2|Energy|Supply [carrier]"), c("Electricity", "Gases", "Liquids", "Other")),
  identical(parts(x, "Emissions|CO2 [sector]"), c("Energy", "Other Capture and Removal")), status(x, "Emissions|CO2 [sector]") == "ok",
  identical(parts(x, "Final Energy [sector]"), c("Carbon Management", "Transportation")),
  flag(x, "Stocks|Other") == "group not clear", !"Stocks|Other" %in% x$rel$part,
  flag(x, "Final Energy|Liquids") == "alone in its group",                  # the only carrier next to two sectors
  all(x$audit$flag[!x$audit$child %in% c("Stocks|Other", "Final Energy|Liquids")] == ""))

########## 3. The template's components come first ##########
x <- check(rbind(
  row("Emissions|CO2", co2, 10, 10), row("Emissions|CO2|AFOLU", co2, 1, 1), row("Emissions|CO2|Energy", co2, 6, 6),
  row("Emissions|CO2|Industrial Processes", co2, 2, 2), row("Emissions|CO2|Energy and Industrial Processes", co2, 8, 8)), version = "v9.1")
stopifnot(
  identical(parts(x, "Emissions|CO2 [definition]"), c("AFOLU", "Energy", "Industrial Processes")),
  abs(other(x, "Emissions|CO2 [definition]", "2020") - 1) < 1e-12,
  grepl("Waste", x$s$absent[x$s$check == "Emissions|CO2 [definition]"]),
  grepl("the definition also names", x$s$what_other_is[x$s$check == "Emissions|CO2 [definition]"]),
  status(x, "Emissions|CO2|Energy and Industrial Processes [definition]") == "ok",
  sum(x$meta$total == "Emissions|CO2|Energy and Industrial Processes") == 1,        # no second check from the rules
  sum(x$meta$total == "Emissions|CO2") == 1,
  all(x$audit$source[x$audit$child %in% c("Emissions|CO2|AFOLU", "Emissions|CO2|Energy")] == "definition"))

########## 4. Several scenarios and regions: the Kyoto explanation is for one cell ##########
kyoto <- function(s, r, k) rbind(
  row("Emissions|Kyoto Gases", ce, 100 * k, 100 * k, s, r), row("Emissions|Kyoto Gases|Energy", ce, 60 * k, 60 * k, s, r),
  row("Emissions|Kyoto Gases|AFOLU", ce, 30 * k, 30 * k, s, r),
  row("Emissions|CO2", co2, 100 * k, 100 * k, s, r), row("Emissions|CO2|Energy", co2, 60 * k, 60 * k, s, r),
  row("Emissions|CO2|AFOLU", co2, 30 * k, 30 * k, s, r))
x <- check(rbind(kyoto("S1", "R1", 1), kyoto("S2", "R1", 1), kyoto("S1", "R2", 2), kyoto("S2", "R2", 2)))
txt <- x$s$what_other_is[x$s$check == "Emissions|Kyoto Gases [sector]"]
stopifnot(
  abs(other(x, "Emissions|Kyoto Gases [sector]", "2020", "S1", "R1") - 10) < 1e-12,
  abs(other(x, "Emissions|Kyoto Gases [sector]", "2020", "S2", "R2") - 20) < 1e-12,
  x$s$at_region[x$s$check == "Emissions|Kyoto Gases [sector]"] == "R2", grepl(", S[12]$", x$s$at[x$s$check == "Emissions|Kyoto Gases [sector]"]),
  grepl("CO2 20($|[^0-9.])", txt), !grepl("CO2 40", txt),
  status(x, "Emissions|Kyoto Gases|Energy [gases]") == "ok")

########## 5. A missing total or missing parts are not a value of other ##########
x <- check(rbind(
  row("Final Energy", ej, NA, 12), row("Final Energy|Electricity", ej, 4, 5), row("Final Energy|Liquids", ej, 6, 7),
  row("Final Energy", ej, 9, 9, r = "R2"),
  row("Final Energy|Electricity", ej, 3, 3, r = "R3"), row("Final Energy|Liquids", ej, 2, 2, r = "R3"),
  row("Final Energy", ej, 0, 0, r = "R4")))
stopifnot(
  cell(x, "Final Energy [carrier]", "2020") == "total missing", is.na(other(x, "Final Energy [carrier]", "2020")),
  cell(x, "Final Energy [carrier]", "2030") == "checked", abs(other(x, "Final Energy [carrier]", "2030")) < 1e-12,
  cell(x, "Final Energy [carrier]", "2020", "R2") == "parts missing", cell(x, "Final Energy [carrier]", "2030", "R3") == "total missing",
  cell(x, "Final Energy [carrier]", "2020", "R4") == "checked",
  status(x, "Final Energy [carrier]") == "total missing",
  x$s$cells_total_missing[x$s$check == "Final Energy [carrier]"] == 3, x$s$cells_parts_missing[x$s$check == "Final Energy [carrier]"] == 2)

########## 6. Kyoto below the top: units and GWP ##########
node <- function(n2o_unit, n2o_value) rbind(
  row("Emissions|Kyoto Gases|Energy", ce, 50 + 28 + 2.65, 50 + 28 + 2.65), row("Emissions|CO2|Energy", co2, 50, 50),
  row("Emissions|CH4|Energy", ch4, 1, 1), row("Emissions|N2O|Energy", n2o_unit, n2o_value, n2o_value))
x <- check(node(n2o, 10))
stopifnot(status(x, "Emissions|Kyoto Gases|Energy [gases]") == "ok", x$meta$partial[x$meta$check == "Emissions|Kyoto Gases|Energy [gases]"] == "f-gases")
x <- check(node("Mt N2O/yr", 0.01))
stopifnot(status(x, "Emissions|Kyoto Gases|Energy [gases]") == "ok")
x <- check(node("t N2O/yr", 10000))
stopifnot(status(x, "Emissions|Kyoto Gases|Energy [gases]") == "units differ", all(is.na(x$vals$other[x$vals$check == "Emissions|Kyoto Gases|Energy [gases]"])))
# an N2O row already in CO2-equivalents (as after step3) is not weighted again
x <- check(node("Mt CO2eq/yr", 2.65))
stopifnot(status(x, "Emissions|Kyoto Gases|Energy [gases]") == "units differ")
stopifnot(cs_mt("kt N2O/yr", "N2O") == 1e-3, cs_mt("Mt CH4/yr", "CH4") == 1, cs_mt("Mt CO2-equiv/yr", "CO2e") == 1, cs_mt("Mt CO2/yr", "CO2e") == 1,
          is.na(cs_mt("Mt CO2eq/yr", "N2O")), is.na(cs_mt("Mt CH4/yr", "N2O")), is.na(cs_mt("EJ/yr", "CO2")), is.na(cs_mt(NA, "CO2")))
# agricultural CH4 with a value of its own (AR6): the top node holds both kinds
ar6 <- list(CH4 = c(other = 29.8, agr = 27), N2O = c(other = 273, agr = 273), source = "test")
x <- check(rbind(
  row("Emissions|Kyoto Gases", ce, 100 + 29.8 * 6 + 27 * 4, 0), row("Emissions|CO2", co2, 100, 0), row("Emissions|CH4", ch4, 10, 0),
  row("Emissions|Kyoto Gases|AFOLU|Agriculture", ce, 27 * 4, 0), row("Emissions|CH4|AFOLU|Agriculture", ch4, 4, 0),
  row("Emissions|Kyoto Gases|AFOLU [NGHGI]", ce, 5, 0), row("Emissions|CO2|AFOLU [NGHGI]", co2, 5, 0)), gwp = ar6)
stopifnot(abs(other(x, "Emissions|Kyoto Gases [gases]", "2020")) < 1e-9, abs(other(x, "Emissions|Kyoto Gases|AFOLU|Agriculture [gases]", "2020")) < 1e-9,
          # no agricultural term on a node whose own CH4 row is not reported
          identical(x$rel$part[x$rel$check == "Emissions|Kyoto Gases|AFOLU [NGHGI] [gases]"], "Emissions|CO2|AFOLU [NGHGI]"))
g <- cs_gwp("AR5")
stopifnot(g$CH4[["other"]] == 28, g$N2O[["other"]] == 265, cs_gwp("AR5", c(CH4 = 30))$CH4[["agr"]] == 30)
if (file.exists(file.path(getwd(), "data/ghg_GWP_AR6.rda"))) {
  g <- cs_gwp("AR6")
  stopifnot(g$source == "AR6", g$CH4[["other"]] != g$CH4[["agr"]])
}

########## 7. A report without a total that has parts; repeated rows ##########
f <- tempfile(fileext = ".csv")
utils::write.csv(rbind(row("GDP|PPP", "billion USD_2010/yr", 1, 2), row("Population", "million", 3, 4)), f, row.names = FALSE)
stopifnot(is.null(run_checksum(f, sub("\\.csv$", "", f))))
# only the Kyoto row and its gases: no parent with children, one check
utils::write.csv(rbind(row("Emissions|Kyoto Gases", ce, 128, 128), row("Emissions|CO2", co2, 100, 100), row("Emissions|CH4", ch4, 1, 1)),
                 f, row.names = FALSE)
s1 <- run_checksum(f, sub("\\.csv$", "", f))
stopifnot(nrow(s1) == 1, s1$status == "ok")
r <- tryCatch(cs_long(rbind(row("Final Energy", ej, 1, 1), row("Final Energy", ej, 1, 1))), error = function(e) conditionMessage(e))
stopifnot(is.character(r), grepl("repeat", r))
# the same rows of two models are not repeats, and each model is checked on its own
two <- rbind(row("Final Energy", ej, 10, 10), row("Final Energy|Electricity", ej, 4, 4), row("Final Energy|Liquids", ej, 6, 6))
m2 <- two; m2$Model <- "M2"; m2$`2020`[1] <- 11
x <- check(rbind(two, m2))
stopifnot(nrow(x$vals[x$vals$check == "Final Energy [carrier]", ]) == 4, sum(x$vals$out) == 1,
          x$s$at_model[x$s$check == "Final Energy [carrier]"] == "M2", grepl("M2|S$", x$s$at[x$s$check == "Final Energy [carrier]"]))

########## 8. One member of an aggregate; a child in another unit; year columns read as numbers ##########
x <- check(rbind(
  row("Secondary Energy|Heat", ej, 5, 5), row("Secondary Energy|Heat|Fossil", ej, 4, 4), row("Secondary Energy|Heat|Coal", ej, 3, 3),
  row("Energy Service|Transportation|Passenger", "billion pkm/yr", 10, 10),
  row("Energy Service|Transportation|Passenger|Rail", "billion pkm/yr", 4, 4), row("Energy Service|Transportation|Passenger|Bus", "billion pkm/yr", 6, 6),
  row("Energy Service|Transportation|Passenger|Public Transport [Share]", "%", 60, 60)))
stopifnot(
  x$s$partial[x$s$check == "Secondary Energy|Heat|Fossil = Coal"] == "one part",
  flag(x, "Energy Service|Transportation|Passenger|Public Transport [Share]") == "unit",
  identical(parts(x, "Energy Service|Transportation|Passenger [mode]"), c("Bus", "Rail")), status(x, "Energy Service|Transportation|Passenger [mode]") == "ok")
big <- do.call(rbind, lapply(1:1200, function(i) row(paste0("V", i), ej, NA, NA)))
big <- rbind(big, row("Final Energy", ej, 10, 12), row("Final Energy|Electricity", ej, 4, 5), row("Final Energy|Liquids", ej, 6, 7))
utils::write.csv(big, f, row.names = FALSE, na = "")
l <- cs_long(cs_read_report(f))
stopifnot(is.numeric(l$value), l$value[l$Variable == "Final Energy" & l$year == "2030"] == 12)
if (requireNamespace("writexl", quietly = TRUE)) {
  fx <- tempfile(fileext = ".xlsx")
  writexl::write_xlsx(big, fx)
  l <- cs_long(cs_read_report(fx))
  stopifnot(is.numeric(l$value), l$value[l$Variable == "Final Energy|Liquids" & l$year == "2030"] == 7)
}

########## 9. The groups file against the v9.1 template and the report of the package's test project ##########
pairs_of <- function(vars) {
  vars <- unique(vars)
  has_bar <- grepl("|", vars, fixed = TRUE)
  p <- data.frame(child = vars[has_bar], parent = sub("\\|[^|]*$", "", vars[has_bar]), stringsAsFactors = FALSE)
  p <- p[p$parent %in% vars, ]
  p$name <- sub("^.*\\|", "", p$child)
  p
}
rep_units <- utils::read.csv(file.path(getwd(), "kaist/core/tests/data/report_variables_v9.1.csv"), comment.char = "#",
                             stringsAsFactors = FALSE, check.names = FALSE)
tpl <- file.path(getwd(), "inst/extdata/template/GCAM9.1/common-definitions-template.csv")
tpl_vars <- utils::read.csv(tpl, skip = which(!grepl("^#", readLines(tpl, n = 50, warn = FALSE)))[1] - 1,
                            check.names = FALSE, stringsAsFactors = FALSE, colClasses = "character")$variable
# every row wins somewhere among the children it fits: a row that fits children and never wins is shadowed by an
# earlier one
fits <- wins <- integer(nrow(rules))
for (vars in list(tpl_vars, rep_units$Variable)) {
  pr <- pairs_of(vars)
  for (p in unique(pr$parent)) {
    for (h in cs_rule_hits(p, pr$name[pr$parent == p], rules)) {
      if (length(h) == 0) next
      fits[h] <- fits[h] + 1L
      wins[h[1]] <- wins[h[1]] + 1L
    }
  }
}
shadowed <- rules[fits > 0 & wins == 0, c("line", "family", "name", "when", "group")]
if (nrow(shadowed) > 0) print(shadowed, row.names = FALSE)
stopifnot(nrow(shadowed) == 0)
if (any(fits == 0)) {
  cat("rows of the groups file that fit no child of the v9.1 template or of the test report (lines):",
      paste(rules$line[fits == 0], collapse = ", "), "\n")
}
# the report of the package's test project: no child alone in a group, none without a clear group
tr <- cs_relations(rep_units, rules, cs_read_definitions("v9.1", rep_units$Variable))
odd <- tr$audit[!tr$audit$flag %in% c("", "unit"), c("parent", "child", "group", "flag")]
if (nrow(odd) > 0) print(odd, row.names = FALSE)
stopifnot(nrow(odd) == 0, sum(tr$meta$kind == "definition") > 0, sum(tr$audit$flag == "unit") == 10)

########## 10. F-gases by node given by the caller (run_checksum(extra = )) ##########
# Two regions with CO2 and HFCs at Product Use; the template has no F-gas row at the node, the caller gives one.
rep8 <- rbind(
  row("Emissions|Kyoto Gases|Product Use", ce, 31, 31, r = "R1"), row("Emissions|CO2|Product Use", co2, 1, 1, r = "R1"),
  row("Emissions|Kyoto Gases|Product Use|ODS Substitutes", ce, 30, 30, r = "R1"),
  row("Emissions|Kyoto Gases|Product Use", ce, 42, 42, r = "R2"), row("Emissions|CO2|Product Use", co2, 2, 2, r = "R2"),
  row("Emissions|Kyoto Gases|Product Use|ODS Substitutes", ce, 40, 40, r = "R2"))
f8 <- tempfile(fileext = ".csv"); utils::write.csv(rep8, f8, row.names = FALSE)
ex8 <- function(regs) do.call(rbind, lapply(regs, function(r) {
  g <- expand.grid(Variable = c("Emissions|F-Gases|Product Use", "Emissions|F-Gases|Product Use|ODS Substitutes"), year = c("2020", "2030"),
                   stringsAsFactors = FALSE)
  data.frame(Model = "M", Scenario = "S", Region = r, Variable = g$Variable, Unit = ce, year = g$year, value = if (r == "R1") 30 else 40,
             stringsAsFactors = FALSE)
}))
pu <- "Emissions|Kyoto Gases|Product Use [gases]"; ods <- "Emissions|Kyoto Gases|Product Use|ODS Substitutes [gases]"
s0 <- run_checksum(f8, tempfile())
s1 <- run_checksum(f8, tempfile(), extra = ex8(c("R1", "R2")))
s2 <- run_checksum(f8, tempfile(), extra = ex8("R1"))
stopifnot(
  s0$partial[s0$check == pu] == "f-gases", s0$status[s0$check == pu] != "ok", !ods %in% s0$check,      # as before: F-gases are the remainder
  s1$partial[s1$check == pu] == "", s1$status[s1$check == pu] == "ok", s1$status[s1$check == ods] == "ok",   # given for every region: complete
  s2$partial[s2$check == pu] == "f-gases", !ods %in% s2$check)                                        # given for one region only: as before

cat("test passed\n")
