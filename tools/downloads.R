# Build the R downloads for the public teaching book after Quarto renders HTML.
config <- yaml::read_yaml("_quarto.yml")
out <- config$project[["output-dir"]]
dest <- file.path(out, "r-code")
dir.create(dest, recursive = TRUE, showWarnings = FALSE)
lines_of <- function(file) readLines(file, warn = FALSE, encoding = "UTF-8")
collapse <- function(x) paste(x, collapse = "\n")
clean <- function(x) gsub("[[:space:]\u00a0]", "", x)
as_code <- function(x) collapse(deparse(x, width.cutoff = 88L, backtick = TRUE))
heading <- function(x) paste0("\n# ", x, " ----")
result_name <- function(x) {
  words <- strsplit(x, "-", fixed = TRUE)[[1]]
  acronyms <- c(pd = "PD", pds = "PDs", roc = "ROC", auc = "AUC", aic = "AIC",
    cds = "CDS", var = "VaR", shap = "SHAP", xgboost = "XGBoost", cds01 = "CDS01")
  paste(ifelse(words %in% names(acronyms), acronyms[words],
    paste0(toupper(substr(words, 1, 1)), substring(words, 2))), collapse = " ")
}
fail <- function(...) stop(..., call. = FALSE)

expand <- function(path) {
  lines <- lines_of(path)
  unlist(lapply(lines, function(x) {
    if (grepl("^\\{\\{< include .*\\.qmd >}}", x))
      expand(file.path(dirname(path), sub("^.*include (.*) >}}.*", "\\1", x)))
    else x
  }), use.names = FALSE)
}

# Match the actual folded code, including chunks that knitr splits around outputs.
read_chunks <- function(lines, page) {
  code <- xml2::xml_text(xml2::xml_find_all(page,
    "//main//details[contains(@class,'code-fold')]//pre/code"))
  starts <- grep("^```\\{r[ ,}]", lines)
  chunks <- list()
  cursor <- 0L
  for (i in starts) {
    if (grepl("(eval|include)\\s*=\\s*FALSE", lines[i])) next
    end <- i + match(TRUE, grepl("^```\\s*$", lines[-seq_len(i)]))
    body <- lines[(i + 1):(end - 1)]
    body <- body[!grepl("^#\\|", body)]
    marker <- tail(lines[seq_len(i - 1)][nzchar(trimws(lines[seq_len(i - 1)]))], 1)
    ids <- character()
    if (length(marker) && startsWith(marker, "<!-- result: ")) {
      ids <- strsplit(sub("^<!-- result: (.*) -->$", "\\1", marker), " ")[[1]]
    }
    target <- clean(collapse(body))
    rendered <- ""
    first <- cursor + 1L
    while (nchar(rendered) < nchar(target)) {
      cursor <- cursor + 1L
      if (cursor > length(code)) fail("Missing rendered code at ", lines[i])
      rendered <- paste0(rendered, clean(code[cursor]))
    }
    if (!identical(target, rendered)) {
      k <- which(strsplit(target, "")[[1]] != strsplit(rendered, "")[[1]])[1]
      fail("Stale HTML at ", lines[i], " near ", substr(target, k, k+45),
           " vs ", substr(rendered, k, k+45))
    }
    chunks[[length(chunks)+1L]] <- list(body = body, ids = ids, blocks = first:cursor,
      label = lines[i], figure = any(grepl("^#\\| label: fig-", lines[(i+1):(end-1)])))
  }
  if (cursor != length(code)) fail("Unmatched rendered code blocks")
  chunks
}

# Keep original formatting and numeric literals. Drop only R comment tokens.
expressions <- function(body) {
  expr <- parse(text = body, keep.source = TRUE)
  tokens <- getParseData(expr)
  comments <- tokens[tokens$token == "COMMENT", ]
  for (i in seq_len(nrow(comments))) {
    j <- comments$line1[i]
    body[j] <- substr(body[j], 1, comments$col1[i] - 1)
  }
  body <- sub("[ \t]+$", "", body)
  refs <- attr(expr, "srcref")
  lapply(seq_along(expr), function(i) {
    ref <- refs[[i]]
    text <- trimws(collapse(body[ref[1]:ref[3]]))
    value <- parse(text = text, keep.source = FALSE)
    if (length(value) != 1L || !identical(as_code(value[[1]]), as_code(expr[[i]])))
      fail("Cannot isolate expression: ", text)
    list(x = value[[1]], text = text)
  })
}

op <- function(x) if (is.call(x)) if (is.symbol(x[[1]])) as.character(x[[1]]) else as_code(x[[1]]) else ""
root <- function(x) if (is.call(x)) root(x[[2]]) else as.character(x)
writers <- function(x) {
  fun <- op(x)
  if (fun %in% c("<-", "=")) return(root(x[[2]]))
  if (fun %in% c("if", "for", "{"))
    return(unique(unlist(lapply(as.list(x)[-1], writers))))
  character()
}
globals <- function(x) {
  fun <- eval(call("function", pairlist(), x))
  codetools::findGlobals(fun)
}

# The printed object is identical to the one passed to kable. Only presentation changes.
output <- function(node) {
  x <- node$x
  if (op(x) %in% c("kable", "knitr::kable")) {
    args <- as.list(x)
    keep <- c(2L, which(names(args) %in% c("digits", "col.names", "row.names")))
    node$x <- as.call(c(list(as.name("show_table")), args[keep]))
    node$text <- as_code(node$x)
  } else if (!op(x) %in% c("str", "CrossTable", "print")) {
    node$text <- paste0("print(\n  ", gsub("\n", "\n  ", node$text), "\n)")
  }
  node
}

# Each writer supersedes the previous value. Replacement assignments, loops and
# conditionals also depend on the old binding. Track the seed of the next draw.
graph <- function(chunks) {
  nodes <- list()
  last <- list()
  results <- list()
  seed <- NULL
  packages <- character()
  for (chunk in chunks) {
    ids <- chunk$ids
    targets <- integer()
    for (node in expressions(chunk$body)) {
      x <- node$x
      fun <- op(x)
      writes <- writers(x)
      name <- if (length(writes) == 1) writes else ""
      if (grepl("^chapter[0-9]+_packages$", name)) packages <- eval(x[[3]])
      if (grepl("^chapter[0-9]+_user_library$", name) ||
          name == "missing_packages" ||
          fun %in% c("invisible", ".libPaths", "library", "suppressPackageStartupMessages",
                     "theme_set", "dir.create", "cat", "stopifnot") ||
          (fun == "if" && !length(writes))) next
      if (fun == "set.seed") {
        seed <- node$text
        next
      }
      # The book caches public files locally. Student sessions use temporary copies.
      if (grepl("^chapter[0-9]+_data_file$", name) || name %in%
          c("climate_raw_directory", "climate_snapshot_paths") ||
          (fun == "for" && as.character(x[[2]]) == "file_id")) next
      if (fun == "if" && grepl("file.exists", node$text, fixed = TRUE)) next
      if (grepl("^dat <- readRDS\\(chapter", node$text)) {
        node$text <- sub("(chapter[0-9]+)_data_file", "public_file(\\1_data_url)", node$text)
      }
      node$text <- gsub('climate_snapshot_paths\\[\\["([a-z]+)"\\]\\]',
        'public_file(paste0(climate_snapshot_base_url, climate_snapshot_files[["\\1"]]))',
        node$text)
      node$x <- parse(text = node$text, keep.source = FALSE)[[1]]
      node$result <- !length(writes)
      if (node$result) node <- output(node)
      node$uses <- if (fun %in% c("<-", "=")) globals(node$x[[3]]) else globals(node$x)
      if (fun %in% c("<-", "=") && is.call(x[[2]]))
        node$uses <- union(node$uses, globals(x[[2]]))
      if (fun %in% c("if", "for"))
        node$uses <- union(node$uses, writes)
      node$deps <- unique(unlist(last[node$uses], use.names = FALSE))
      node$input <- FALSE
      if (!is.null(seed) && grepl("(rnorm|runif|sample|sapply|lapply|mvrnorm|xgb.train)\\(", node$text)) {
        node$text <- paste(seed, node$text, sep = "\n")
        seed <- NULL
      } else if (fun %in% c("<-", "=") && is.symbol(x[[2]]) && !length(node$deps)) {
        node$input <- is.numeric(x[[3]]) || is.logical(x[[3]]) ||
          (is.character(x[[3]]) && name == "group_variable") ||
          (op(x[[3]]) %in% c("c",":","list","seq","rep","data.frame","*") &&
           !grepl("table|checklist|summary|labels|colors|palette|scenario_table|_map|_bridge|snapshot",
                  name) && nchar(node$text) < 800)
      }
      n <- length(nodes) + 1L
      nodes[[n]] <- node
      if (node$result) targets <- c(targets, n)
      for (key in writes) last[[key]] <- n
    }
    if (length(ids) == 1L && grepl("@", ids)) {
      parts <- strsplit(ids, "@")[[1]]
      ids <- parts[1]
      variables <- strsplit(parts[2], "+", fixed = TRUE)[[1]]
      if (length(targets) || !all(variables %in% names(last))) fail("Invalid output: ", ids)
      expr <- if (identical(variables, "losses")) "head(losses)" else
        paste0("c(", paste(variables, "=", variables, collapse = ", "), ")")
      n <- length(nodes) + 1L
      nodes[[n]] <- list(text = paste0("print(", expr, ")"), result = TRUE,
        uses = variables, input = FALSE, deps = unlist(last[variables]))
      targets <- n
    }
    if (!length(ids) && !length(targets)) next
    if (length(ids) != length(targets) &&
        !(chunk$figure && length(ids)==1 && length(targets)==2))
      fail(chunk$label, " unmatched results: ", paste(ids, collapse=" "), " / ",
           paste(vapply(nodes[targets], function(n) substr(n$text,1,65), ""),collapse=" | "))
    blocks <- chunk$blocks
    if (length(blocks) > length(ids) && any(grepl("^cat\\(", chunk$body)))
      blocks <- tail(blocks, length(ids))
    for (j in seq_along(ids)) {
      id <- ids[j]
      if (!grepl("^[a-z0-9-]+$", id) || id %in% names(results)) fail("Invalid id: ",id)
      selected <- if (length(ids)==1) targets else targets[j]
      needed <- selected
      repeat {
        extra <- setdiff(unlist(lapply(nodes[needed], function(n) n$deps)), needed)
        if (!length(extra)) break
        needed <- c(needed, extra)
      }
      results[[id]] <- list(nodes = sort(needed), block = blocks[j],
        figure = chunk$figure, targets = selected)
    }
  }
  list(nodes = nodes, results = results, packages = setdiff(packages, "knitr"))
}

# Functions below are embedded only in scripts that need them.
public_file <- function(url) {
  path <- file.path(tempdir(), paste0(basename(dirname(url)), "-", basename(url)))
  if (!file.exists(path)) {
    tmp <- tempfile()
    for (attempt in 1:3) {
      status <- try(utils::download.file(url, tmp, mode = "wb", quiet = TRUE), silent = TRUE)
      if (identical(status, 0L) && file.size(tmp) > 0) break
      if (attempt == 3) stop("Check the internet connection and try again: ", url)
      Sys.sleep(attempt)
    }
    if (!file.rename(tmp, path)) stop("Cannot cache ", basename(url))
  }
  path
}

show_table <- function(x, digits = NULL, col.names = NULL, row.names = FALSE) {
  x <- as.data.frame(x)
  if (!is.null(col.names)) names(x) <- col.names
  for (i in seq_along(x)) {
    if (is.numeric(x[[i]]) && !is.null(digits))
      x[[i]] <- round(x[[i]], rep_len(digits, ncol(x))[i])
    if (is.character(x[[i]])) {
      x[[i]] <- gsub("<br */?>", "; ", x[[i]])
      x[[i]] <- gsub("&lt;", "<", gsub("&gt;", ">", x[[i]], fixed = TRUE), fixed = TRUE)
    }
  }
  print(x, row.names = row.names, right = FALSE)
}

load_packages <- function(packages) {
  minimum <- c(xgboost = "3.0.0", dplyr = "1.1.0", ggplot2 = "3.5.0")
  ready <- function(pkg) {
    length(find.package(pkg, quiet = TRUE)) > 0 &&
      (!pkg %in% names(minimum) || packageVersion(pkg) >= minimum[[pkg]]) &&
      requireNamespace(pkg, quietly = TRUE)
  }
  missing <- packages[!vapply(packages, ready, logical(1))]
  if (length(missing)) {
    message("Installing from CRAN: ", paste(missing, collapse = ", "))
    lib <- .libPaths()[1]
    if (file.access(lib, 2) != 0) {
      lib <- strsplit(Sys.getenv("R_LIBS_USER"), .Platform$path.sep, fixed = TRUE)[[1]][1]
      if (is.na(lib)) stop("R has no writable personal package library.")
      dir.create(lib, recursive = TRUE, showWarnings = FALSE)
      .libPaths(c(lib, .libPaths()))
    }
    install.packages(missing, lib = lib, repos = "https://cloud.r-project.org")
  }
  for (pkg in packages) {
    if (!ready(pkg)) stop("Cannot load ", pkg, ". Check your R version and CRAN access.")
    suppressPackageStartupMessages(library(pkg, character.only = TRUE))
  }
}
helper <- function(name) paste0(name, " <- ", as_code(get(name)), "\n")

# Use exports rather than loading every package in a chapter for each exercise.
exports <- new.env(parent = emptyenv())
required <- function(nodes, packages) {
  uses <- unique(unlist(lapply(nodes, function(n) n$uses)))
  text <- collapse(vapply(nodes, function(n) n$text, ""))
  packages <- unique(c(packages, "tibble"))
  needed <- character()
  for (pkg in packages) {
    if (is.null(exports[[pkg]])) exports[[pkg]] <- getNamespaceExports(pkg)
    if (grepl(paste0(pkg, "::"), text, fixed = TRUE) || any(uses %in% exports[[pkg]])) {
      needed <- c(needed, pkg)
      uses <- setdiff(uses, exports[[pkg]])
    }
  }
  needed
}

make_script <- function(g, ids, title, all = FALSE) {
  selected <- sort(unique(unlist(lapply(g$results[ids], function(r) r$nodes))))
  nodes <- g$nodes[selected]
  packages <- required(nodes, g$packages)
  source <- collapse(vapply(nodes, function(n) n$text, ""))
  # Only move independent inputs ahead of the computations. A chapter can
  # reassign the same symbol in later exercises, so retain its source order.
  inputs <- if (all) integer() else selected[vapply(nodes, function(n) n$input, TRUE)]
  body <- function(indices) vapply(g$nodes[indices], function(n) n$text, "")
  code <- c(paste("#", title), if (!all) paste("#", result_name(ids)),
    "# Dr. Martin Lozano | Credit Risk Modeling with R",
    "# GPL-3.0 | https://github.com/mlozanoqf/tutorial_arf/blob/main/LICENSE",
    if (all) "# Run common preparation first, then the sections in order.",
    if (length(inputs)) c(heading("Inputs and assumptions"), body(inputs)),
    if (all) heading("Common preparation") else if (length(packages)) heading("Required packages"),
    if (length(packages)) c(helper("load_packages"),
      paste0("load_packages(", as_code(packages), ")")),
    if (grepl("public_file(", source, fixed = TRUE))
      c(heading("Data preparation"), helper("public_file")),
    if (grepl("show_table(", source, fixed = TRUE))
      c(if (!all) heading("Table formatting"), helper("show_table")))
  done <- inputs
  # Preserve the order of side effects and overwritten variables. Keep shared
  # definitions where they first occur and point later sections to prerequisites.
  owner <- rep("", length(g$nodes))
  for (id in ids) {
    r <- g$results[[id]]
    upto <- if (all) selected[selected <= max(r$targets)] else r$nodes
    todo <- setdiff(upto, done)
    calc <- setdiff(todo, r$targets)
    if (all) {
      # Place the shared setup before the first result instead of folding it
      # into a later exercise that happens to follow it in the source.
      if (id == ids[1]) {
        prep <- setdiff(calc, r$nodes)
        code <- c(code, body(prep))
        calc <- setdiff(calc, prep)
        done <- c(done, prep)
        owner[prep] <- "Common preparation"
        todo <- setdiff(todo, prep)
      }
      shared <- unique(owner[intersect(r$nodes, done)])
      code <- c(code, heading(result_name(id)),
        if (length(shared)) paste("# Uses:", paste(shared, collapse = ", ")))
    } else if (length(calc)) code <- c(code, heading("Calculations"))
    code <- c(code, body(calc),
      if (!all) heading(if (r$figure) "Figures" else "Results"),
      body(r$targets))
    owner[todo] <- result_name(id)
    done <- c(done, todo)
  }
  if (!setequal(done, selected)) fail("Lost computation in ", title)
  code <- sub("[ \t]+$", "", strsplit(collapse(code), "\n", fixed = TRUE)[[1]])
  parse(text = code)
  if (any(grepl("rm\\(list|setwd\\(|\\b[A-Za-z]:[/\\\\]|knitr::|^#\\|", code)))
    fail("Non-portable statement in ", title, " ", ids[1])
  code
}

button <- function(file, name, all = FALSE) {
  label <- if (all) "Download All Chapter Results" else "Download R Code"
  sprintf(paste0('<div class="r-download%s"><a href="r-code/%s" download="%s" ',
    'aria-label="%s: %s"><i class="bi bi-download" aria-hidden="true"></i>%s</a></div>'),
    if (all) " r-download-chapter" else "", file, file, label, name, label)
}

build <- function(path) {
  lines <- expand(path)
  if (!any(grepl("^```\\{r[ ,}]", lines))) return(NULL)
  html <- file.path(out, sub("\\.qmd$", ".html", path))
  if (!file.exists(html)) fail("Missing chapter: ", html)
  raw <- lines_of(html)
  raw <- raw[!startsWith(raw, '<div class="r-download')]
  page <- xml2::read_html(collapse(raw), encoding = "UTF-8")
  chunks <- read_chunks(lines, page)
  g <- graph(chunks)
  ids <- names(g$results)
  if (!length(ids)) return(NULL)
  title <- xml2::xml_text(xml2::xml_find_first(page, "//h1//span[@class='chapter-title']"))
  number <- as.integer(xml2::xml_text(xml2::xml_find_first(page, "//h1//span[@class='chapter-number']")))
  prefix <- sprintf("chapter-%02d-", number)
  section <- paste("Chapter", number, "|", title)
  chapter_id <- gsub("[^a-z0-9]+", "-", tolower(title))
  names <- paste0(prefix, c(chapter_id, ids), ".R")
  header <- grep('<header id="title-block-header"', raw, fixed = TRUE)
  locations <- c(min(which(seq_along(raw) > header & startsWith(raw, "</header>"))),
    grep("</details>", raw, fixed = TRUE)[
    vapply(g$results, function(r) r$block, 1L)])
  if (anyNA(locations) || anyDuplicated(locations) || anyDuplicated(names))
    fail("Ambiguous download location: ", path)
  for (i in seq_along(names)) {
    all <- i == 1
    id <- if (all) ids else ids[i-1]
    code <- make_script(g, id, section, all)
    file <- file.path(dest, names[i])
    writeLines(enc2utf8(code), file, useBytes = TRUE)
    if (!identical(lines_of(file), unname(code))) fail("Stale script: ", file)
    link <- button(names[i], if (all) title else result_name(id), all)
    raw[locations[i]] <- paste(raw[locations[i]], link, sep = "\n")
  }
  check <- xml2::read_html(collapse(raw), encoding = "UTF-8")
  links <- xml2::xml_find_all(check, "//main//a[@download and not(ancestor::details)]")
  if (!identical(xml2::xml_attr(links, "href"), paste0("r-code/", names)) ||
      !identical(xml2::xml_attr(links, "download"), names)) fail("Invalid links: ", path)
  writeLines(enc2utf8(raw), html, useBytes = TRUE)
  message(title, " | ", length(ids), " individual files + chapter")
  data.frame(page = basename(html), file = names, type = c("chapter",
    vapply(g$results, function(r) if (r$figure) "figure" else "result", "")))
}

chapters <- Filter(is.character, config$book$chapters)
partial <- identical(tolower(Sys.getenv("QUARTO_PROJECT_RENDER_ALL")), "false") &&
  !nzchar(Sys.getenv("GITHUB_ACTIONS"))
if (partial) {
  files <- strsplit(Sys.getenv("QUARTO_PROJECT_OUTPUT_FILES"), "\n")[[1]]
  chapters <- Filter(function(f) sub("\\.qmd$", ".html", f) %in% basename(files), chapters)
}
inventory <- do.call(rbind, lapply(chapters, build))
if (!partial) {
  if (!nrow(inventory) || anyDuplicated(inventory$file)) fail("Invalid download inventory")
  write.csv(inventory, file.path(dest, "inventory.csv"), row.names = FALSE)
}
