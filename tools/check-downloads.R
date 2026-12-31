# Run from the repository root. Each file gets its own R process and empty directory.
args <- commandArgs(trailingOnly = TRUE)
if (length(args) && args[1] == "--one") {
  path <- normalizePath(args[2], mustWork = TRUE)
  setwd(tempdir())
  options(browser = function(url, ...) invisible(NULL),
          viewer = function(url, ...) invisible(NULL), warn = 1)
  pdf("plots.pdf", width = 10, height = 7)
  source(path, echo = FALSE, encoding = "UTF-8")
  invisible(dev.off())
  if (args[3] == "figure" && file.size("plots.pdf") < 4000 &&
      !any(grepl("plot_ly\\(", readLines(path)))) stop("No plot was drawn")
  quit(status = 0L)
}

directory <- if (length(args)) args[1] else "_book/r-code"
inventory <- read.csv(file.path(directory, "inventory.csv"))
if (length(args) > 1) inventory <- inventory[grepl(args[2], inventory$file), ]
stopifnot(nrow(inventory) > 0, !anyDuplicated(inventory$file))
Sys.setenv(OMP_NUM_THREADS = "2", OPENBLAS_NUM_THREADS = "1", MKL_NUM_THREADS = "1")
run <- function(i, inventory, directory) {
  file <- inventory$file[i]
  path <- file.path(directory, file)
  result <- system2(file.path(R.home("bin"), "Rscript"),
    c("--vanilla", "tools/check-downloads.R", "--one", shQuote(path), inventory$type[i]),
    stdout = TRUE, stderr = TRUE)
  if (!is.null(attr(result, "status"))) {
    return(paste(file, paste(tail(result, 6), collapse = "\n"), sep = "\n"))
  }
  NULL
}
workers <- min(nrow(inventory), as.integer(Sys.getenv("CHECK_WORKERS", "4")))
cluster <- parallel::makeCluster(workers)
errors <- parallel::parLapplyLB(cluster, seq_len(nrow(inventory)), run, inventory, directory)
parallel::stopCluster(cluster)
errors <- unlist(errors)
message(nrow(inventory) - length(errors), "/", nrow(inventory), " clean sessions passed")
if (length(errors)) stop(paste(errors, collapse = "\n"), call. = FALSE)
