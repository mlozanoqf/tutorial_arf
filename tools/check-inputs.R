# Regression tests on the same files a student downloads.
args <- commandArgs(trailingOnly = TRUE)
directory <- normalizePath(if (length(args)) args[1] else "_book/r-code")
setwd(tempdir())
pdf("checks.pdf", width = 10, height = 6)
exercise <- function(id, before, after, check) {
  original <- readLines(file.path(directory, paste0("chapter-", id, ".R")), encoding = "UTF-8")
  stopifnot(sum(original == before) == 1)
  run <- function(value) {
    script <- tempfile(fileext = ".R")
    writeLines(replace(original, original == before, value), script)
    env <- new.env(parent = globalenv())
    console <- capture.output(source(script, local = env, echo = FALSE, encoding = "UTF-8"))
    check(env, console)
  }
  a <- run(before)
  b <- run(after)
  stopifnot(!identical(a, b), identical(run(before), a))
  message(id, " | ", a, " -> ", b, " -> ", a)
}

exercise("01-home-ownership-default-rates", 'group_variable <- "home"',
  'group_variable <- "grade"', function(e, console) {
    d <- e$home_default_summary
    rates <- tapply(as.numeric(as.character(e$dat$loan_st)), e$dat[[e$group_variable]], mean)
    stopifnot(sum(d$loans) == 29092, e$group_variable == names(d)[1],
      all(abs(d$default_rate - rates[as.character(d[[1]])]) < 1e-10),
      any(grepl(e$group_variable, console)))
    nrow(d)
  })
exercise("01-interest-rate-histogram", "bin_width <- 0.5", "bin_width <- 1",
  function(e, console) {
    bars <- ggplot2::ggplot_build(ggplot2::last_plot())$data[[1]]
    stopifnot(all(abs(bars$xmax - bars$xmin - e$bin_width) < 1e-8),
              sum(bars$count) == sum(!is.na(e$dat$int)))
    nrow(bars)
  })

original <- "pd_cum <- c(0.01, 0.03, 0.06, 0.10, 0.15)"
changed <- sub("0.15", "0.25", original, fixed = TRUE)
exercise("05-cumulative-pd-thresholds", original, changed, function(e, console) {
  p <- e$pd_cum[5]
  stopifnot(abs(e$pd_incremental[5] - (p - 0.10)) < 1e-10,
            abs(e$threshold_check[5] - p) < 1e-10,
            any(grepl(sprintf("%.6f", qnorm(p)), console, fixed = TRUE)),
            any(grepl(sprintf("%.2f%%", 100*p), console, fixed = TRUE)))
  e$default_threshold[5]
})
exercise("05-four-firm-scenarios", original, changed, function(e, console) {
  p <- e$pd_cum[5]
  d <- e$threshold_scenario_example
  stopifnot(all(d$Default_threshold == qnorm(p)),
            all(d[["Y_i(5)"]] == c(1, 1, as.integer(p == 0.25), 0)),
            startsWith(d$Interpretation[3], if (p == 0.25) "Default" else "Survival"),
            any(grepl(sprintf("%.6f", qnorm(p)), console, fixed = TRUE)))
  sum(d[["Y_i(5)"]])
})
exercise("05-default-threshold-areas", original, changed, function(e, console) {
  p <- e$pd_cum[5]
  plot <- ggplot2::ggplot_build(ggplot2::last_plot())
  area <- plot$data[[1]]
  right <- area[area$PANEL == 2, ]
  mass <- sum(diff(right$x) * head(right$y, -1))
  stopifnot(abs(mass - p) < 0.001,
            any(plot$data[[4]]$xintercept == qnorm(p)),
            paste0("z = ", sprintf("%.3f", qnorm(p))) %in% plot$data[[5]]$label,
            sprintf("Year 5 PD = %.2f%%", 100*p) %in% plot$layout$layout$Horizon)
  round(mass, 4)
})
invisible(dev.off())
