# Test of the functions that write the report rows and of the CH4, N2O and F-gas functions, on small made-up tables.
# usage (repo root): Rscript kaist/rok/tests/test_report_rows.R
source(file.path(getwd(), "kaist/rok/modules/inventory_co2.R"))
source(file.path(getwd(), "kaist/rok/modules/inventory_gases.R"))
row <- function(region, variable, unit, a, b) data.frame(Model = "M", Scenario = "S", Region = region, Variable = variable, Unit = unit,
                                                         `2005` = a, `2021` = b, check.names = FALSE, stringsAsFactors = FALSE)
co2 <- "Mt CO2/yr"; ky <- "Mt CO2-equiv/yr"
report <- rbind(
  row("R1", "Emissions|CO2", co2, 97, 118), row("R1", "Emissions|CO2|AFOLU", co2, -3, -2),
  row("R1", "Emissions|CO2|Energy", co2, 100, 120), row("R1", "Emissions|CO2|Energy and Industrial Processes", co2, 100, 120),
  row("R1", "Emissions|CH4", "Mt CH4/yr", 1, 2), row("R1", "Emissions|CH4|Industrial Processes", "Mt CH4/yr", 1, 2),
  row("R1", "Emissions|Kyoto Gases", ky, 112, 131), row("R1", "Emissions|Kyoto Gases|Energy", ky, 115, 133),
  row("R1", "Emissions|Kyoto Gases|AFOLU", ky, -3, -2), row("R1", "Final Energy", "EJ/yr", 5, 6),
  row("World", "Emissions|CO2", co2, 197, 218), row("World", "Emissions|CO2|Energy", co2, 200, 220),
  row("World", "Emissions|CH4|Industrial Processes", "Mt CH4/yr", 3, 4), row("World", "Emissions|Kyoto Gases|Energy", ky, 215, 233))
v <- function(var, a, b) data.frame(scenario = "S", region = "R1", var = var, year = c(2005, 2021), value = c(a, b), stringsAsFactors = FALSE)
vars <- rbind(v("Emissions|CO2", 100, 120), v("Emissions|CO2|Energy and Industrial Processes", 100, 120), v("Emissions|CO2|Energy", 80, 90),
              v("Emissions|CO2|Industrial Processes", 20, 30), v("Emissions|CO2|Not In Template", 1, 1))
template <- c(unique(report$Variable), "Emissions|CO2|Industrial Processes", "Emissions|Kyoto Gases|Industrial Processes", "Emissions|CH4|Energy",
              "Emissions|CH4|Energy|Demand", "Emissions|CH4|Energy|Demand|Industry", "Emissions|CH4|Energy and Industrial Processes",
              "Emissions|Kyoto Gases|Product Use", "Emissions|Kyoto Gases|Product Use|ODS Substitutes")
get <- function(d, region, variable) as.numeric(d[d$Region == region & d$Variable == variable, c("2005", "2021")])

# CO2 rows
r <- rok_replace_co2(report, vars, "R1", template)
stopifnot(all.equal(get(r, "R1", "Emissions|CO2|Energy"), c(80, 90)),
          all.equal(get(r, "R1", "Emissions|CO2|Industrial Processes"), c(20, 30)),
          all.equal(get(r, "R1", "Emissions|CO2"), c(97, 118)),
          all.equal(get(r, "R1", "Emissions|CO2|AFOLU"), c(-3, -2)),
          all.equal(get(r, "World", "Emissions|CO2|Energy"), c(180, 190)),
          all.equal(get(r, "World", "Emissions|CO2|Industrial Processes"), c(20, 30)),
          all.equal(get(r, "World", "Emissions|CO2"), c(197, 218)),
          all.equal(get(r, "R1", "Final Energy"), c(5, 6)),
          identical(attr(r, "skipped"), "Emissions|CO2|Not In Template"),
          !any(duplicated(r[, c("Scenario", "Region", "Variable")])))

# CH4 of a sector that burns fuel: from industrial processes to energy
sub <- data.frame(Units = "Tg", scenario = "S", region = "R1", sector = c("iron and steel", "iron and steel", "cooling_d2", "cooling_d2"),
                  subsector = c("BLASTFUR", "BLASTFUR", "electricity", "electricity"), ghg = c("CH4", "CH4", "HFC134a", "HFC134a"),
                  year = c(2005, 2021, 2005, 2021), value = c(1, 2, 10, 20), stringsAsFactors = FALSE)
smap <- data.frame(sector = "iron and steel", subsector = NA_character_, ghg = "CH4", unit_conv = 1,
                   var = c("Emissions|CH4", "Emissions|CH4|Industrial Processes"), stringsAsFactors = FALSE)
rmap <- data.frame(ghg = character(0), resource = character(0), unit_conv = numeric(0), var = character(0), stringsAsFactors = FALSE)
res0 <- data.frame(scenario = character(0), region = character(0), resource = character(0), ghg = character(0), year = numeric(0), value = numeric(0))
same <- rok_nonco2_variables(sub, res0, smap, rmap, rules = NULL, template_vars = template, region = "R1", gases = "CH4")
stopifnot(setequal(same$var, c("Emissions|CH4", "Emissions|CH4|Industrial Processes")))
rules <- data.frame(sector = "iron and steel", inventory_code = "1.A.2.a", node = "Energy|Demand|Industry", stringsAsFactors = FALSE)
ch4 <- rok_nonco2_variables(sub, res0, smap, rmap, rules = rules, template_vars = template, region = "R1", gases = "CH4")
stopifnot(setequal(ch4$var, c("Emissions|CH4", "Emissions|CH4|Energy", "Emissions|CH4|Energy|Demand", "Emissions|CH4|Energy|Demand|Industry",
                              "Emissions|CH4|Energy and Industrial Processes")))
r <- rok_replace_gas(r, ch4, "R1", "Emissions|CH4", "Mt CH4/yr", template)
stopifnot(all.equal(get(r, "R1", "Emissions|CH4|Industrial Processes"), c(0, 0)),
          all.equal(get(r, "R1", "Emissions|CH4|Energy"), c(1, 2)),
          all.equal(get(r, "R1", "Emissions|CH4"), c(1, 2)),
          all.equal(get(r, "World", "Emissions|CH4|Industrial Processes"), c(2, 2)),
          all.equal(get(r, "World", "Emissions|CH4|Energy"), c(1, 2)))

# F-gases by node, and the Kyoto rows as the sum of the gases
nodes <- data.frame(sector = "cooling", subsector = "*", family = "*", inventory_code = "2.F.1", node = "Product Use|ODS Substitutes", stringsAsFactors = FALSE)
fg <- rok_fgas(sub, NULL, data.frame(gas = "HFC134a", GWP = 1.3), nodes, "R1")
stopifnot(all.equal(fg$totals$value[fg$totals$var == "Emissions|HFC"], c(10, 20)),
          all.equal(sort(unique(fg$kyoto$var)), sort(c("Emissions|Kyoto Gases", "Emissions|Kyoto Gases|Product Use", "Emissions|Kyoto Gases|Product Use|ODS Substitutes"))))
k <- rok_rebuild_kyoto(r, fg$kyoto, "R1", template, gwp_ch4 = 28, gwp_n2o = 265)
stopifnot(all.equal(get(k, "R1", "Emissions|Kyoto Gases|Energy"), c(80 + 28, 90 + 56)),
          all.equal(get(k, "R1", "Emissions|Kyoto Gases|Industrial Processes"), c(20, 30)),
          all.equal(get(k, "R1", "Emissions|Kyoto Gases|Product Use|ODS Substitutes"), c(13, 26)),
          all.equal(get(k, "R1", "Emissions|Kyoto Gases"), c(97 + 28 + 13, 118 + 56 + 26)),
          all.equal(get(k, "R1", "Emissions|Kyoto Gases|AFOLU"), c(-3, -2)),
          all.equal(get(k, "World", "Emissions|Kyoto Gases|Energy"), c(215 + 108 - 115, 233 + 146 - 133)))
kv <- rok_kyoto_variables(vars[vars$var != "Emissions|CO2|Not In Template", ], ch4, ch4[0, ], fg$kyoto, 28, 265)
stopifnot(all.equal(kv$value[kv$var == "Emissions|Kyoto Gases" & kv$year == 2021], 120 + 56 + 26))

# sources the package leaves out of the Kyoto rows of the other regions
rs <- data.frame(scenario = "S", region = "World2", resource = "crude oil", year = 2021, value = 3, stringsAsFactors = FALSE)
rep2 <- rbind(row("World2", "Emissions|Kyoto Gases", ky, 10, 20), row("World", "Emissions|Kyoto Gases", ky, 110, 120))
tv <- c("Emissions|Kyoto Gases", "Emissions|Kyoto Gases|Energy", "Emissions|Kyoto Gases|Energy|Supply", "Emissions|Kyoto Gases|Energy|Supply|Fugitive",
        "Emissions|Kyoto Gases|Energy and Industrial Processes")
o <- rok_kyoto_add_left_out(rep2, rs, sub[0, ], smap, 28, 265, skip = "R1", template_vars = tv)
stopifnot(all.equal(get(o, "World2", "Emissions|Kyoto Gases"), c(10, 20 + 11)), all.equal(get(o, "World", "Emissions|Kyoto Gases"), c(110, 120 + 11)),
          all.equal(get(o, "World2", "Emissions|Kyoto Gases|Energy|Supply|Fugitive"), c(0, 11)), all.equal(attr(o, "added")$resource[["2021"]], 11))

# Production of high-value chemicals (functions.R): Mt of the routes for every region; Production|Chemicals and World move by the change
source(file.path(getwd(), "kaist/rok/functions.R"))
mt <- "Mt/yr"
rp <- rbind(row("R1", "Production|Chemicals", mt, 0.9, 1.0), row("R1", "Production|Chemicals|High-Value Chemicals", mt, 0.5, 0.6),
            row("R1", "Production|Chemicals|Ammonia", mt, 0.4, 0.4), row("R2", "Production|Chemicals|Ammonia", mt, 1, 1),
            row("World", "Production|Chemicals", mt, 1.9, 2.0), row("World", "Production|Chemicals|High-Value Chemicals", mt, 0.5, 0.6))
q <- data.frame(scenario = "S", region = c("R1", "R1", "R1", "R2", "R2"), technology = "t", year = c(2005, 2021, 2021, 2005, 2021),
                value = c(30, 25, 15, 10, 20), stringsAsFactors = FALSE)
h <- rok_hvc_production(rp, list(S = list("high-value chemicals production by tech" = q)))
stopifnot(all.equal(get(h, "R1", "Production|Chemicals|High-Value Chemicals"), c(30, 40)), all.equal(get(h, "R1", "Production|Chemicals"), c(30.4, 40.4)),
          all.equal(get(h, "R2", "Production|Chemicals|High-Value Chemicals"), c(10, 20)), all.equal(get(h, "R2", "Production|Chemicals"), c(11, 21)),
          all.equal(get(h, "World", "Production|Chemicals|High-Value Chemicals"), c(40, 60)), all.equal(get(h, "World", "Production|Chemicals"), c(41.4, 61.4)))
cat("test passed\n")
