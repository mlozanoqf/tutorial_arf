# RStudio downloads

`quarto render` runs `tools/downloads.R` after rendering the book. The generator reads the chapter order from `_quarto.yml`, expands includes, parses R expressions and matches each source chunk against its rendered code folds. It writes standalone scripts and a [per-result inventory](https://mlozanoqf.github.io/tutorial_arf/r-code/inventory.csv) under `_book/r-code/`. Generated HTML and scripts stay out of Git.

## Coverage

Each computational chapter has one chapter script. The inventory includes each displayed R table, plot, model printout and numeric example. A block with several tables has a separate download for each. The random and perfect ROC plots include their AUC checks. The two interactive Merton surfaces use Plotly. The loan examples read the public RDS at a fixed commit. Climate exercises select the required CSV from the frozen public NGFS release.

Preparation, model helpers and intermediate expressions travel with the results that use them. The two static Markdown comparison tables (the Merton option analogy and the physical versus pricing probability comparison), prose, equations, chapter setup, the disabled loan-data construction block and optional live API refresh utilities have no standalone computed output. R-generated teaching checklists and mapping tables are included. Console tables retain the computed rows, column headings and requested rounding without requiring knitr or HTML.

## Editing

- Add a unique descriptive marker such as `<!-- result: interest-rate-histogram -->` immediately before an executable chunk. Keep editable assumptions in ordinary top-level assignments. Include required packages in the chapter's package vector.
- For several displayed tables in the same chunk, list the slugs in order, separated by spaces. For a calculation referenced inline, `<!-- result: ford-yield@ford_benchmark_ytm -->` requests explicit output of that binding. Separate multiple bindings with `+`. Keep setup-only chunks unmarked.
- Use one top-level statement per line, ordinary assignments and explicit function arguments. Put seeds before the random draw. Dynamic lookup, hidden side effects, unusual output devices and new external file types require a generator rule and a reproduction test. When changing data, update the public snapshot reference and the checked-in data together.
- Section dependencies are computed from symbol reads, writes, replacements and control flow. A later reassignment supersedes the old value. The chapter script retains execution order and shares calculations across sections. The generator rejects unmarked outputs, ambiguous markers or locations, source/HTML mismatches, invalid R and missing or incorrect download links.

## Checks

Run from the project root with the same R libraries as the book. The publication workflow runs both tests before upload.

```sh
quarto render
Rscript --vanilla tools/check-downloads.R
Rscript --vanilla tools/check-inputs.R
```

The first test runs every script via `source()` in its own R process and temporary directory. Set `CHECK_WORKERS` to limit concurrency. The second changes and restores the housing grouping, histogram bin width and Hull cumulative PD. It inspects actual table values, default indicators, ggplot layers, labels and shaded mass. Both accept a directory containing published files as their first argument. The isolated-session test accepts a filename regular expression as a second argument.
