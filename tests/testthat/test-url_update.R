# These tests talk only to a local webfakes server, so they need no internet
# access. `url_update()` reports via cli; expect_snapshot() captures that, with
# the random port scrubbed via `scrub_urls`.

test_that("url_update() rewrites permanently moved URLs in the source", {
  skip_on_cran()

  web <- local_url_server()
  moved <- web$url("/moved")
  target <- web$url("/ok")

  # A minimal "package" directory containing a file that references the URL.
  root <- withr::local_tempdir()
  file <- "URLS.txt"
  writeLines(c("See here:", moved, "done."), file.path(root, file))

  db <- local_url_db(moved, parents = file)
  res <- url_check(root, db = db, progress = FALSE, fail = FALSE)

  expect_snapshot(url_update(root, results = res), transform = scrub_urls)

  updated <- readLines(file.path(root, file))
  expect_true(any(grepl(target, updated, fixed = TRUE)))
  expect_false(any(grepl(moved, updated, fixed = TRUE)))
})

test_that("url_update() also rewrites README.Rmd when updating README.md", {
  skip_on_cran()

  web <- local_url_server()
  moved <- web$url("/moved")
  target <- web$url("/ok")

  root <- withr::local_tempdir()
  writeLines(c("readme md", moved), file.path(root, "README.md"))
  writeLines(c("readme rmd", moved), file.path(root, "README.Rmd"))

  # `url_update()` looks for README.Rmd relative to the working directory.
  withr::local_dir(root)

  db <- local_url_db(moved, parents = "README.md")
  res <- url_check(root, db = db, progress = FALSE, fail = FALSE)

  expect_snapshot(url_update(root, results = res), transform = scrub_urls)

  # Both files were rewritten.
  for (file in c("README.md", "README.Rmd")) {
    updated <- readLines(file.path(root, file))
    expect_true(any(grepl(target, updated, fixed = TRUE)))
    expect_false(any(grepl(moved, updated, fixed = TRUE)))
  }
})

test_that("url_update() validates its arguments", {
  expect_error(url_update(c("a", "b")), "`path` must be a single string")
  expect_error(
    url_update(".", results = 1),
    "`results` must be a data frame"
  )
})

test_that("url_update() leaves plain errors untouched", {
  skip_on_cran()

  web <- local_url_server()
  bad <- web$url("/notfound")

  root <- withr::local_tempdir()
  file <- "URLS.txt"
  writeLines(bad, file.path(root, file))

  db <- local_url_db(bad, parents = file)
  res <- url_check(root, db = db, progress = FALSE, fail = FALSE)

  expect_snapshot(url_update(root, results = res), transform = scrub_urls)

  expect_equal(readLines(file.path(root, file)), bad)
})

test_that("url_update() skips PDF files without modifying them or warning (#57)", {
  root <- withr::local_tempdir()
  file <- "vignette.pdf"
  raw_pdf <- c(charToRaw("%PDF-1.4\n"), as.raw(c(0x00, 0x0a)))
  writeBin(raw_pdf, file.path(root, file))

  res <- data.frame(
    URL = "https://example.com/old",
    From = I(list(file)),
    Status = "200",
    Message = "OK",
    New = "https://example.com/new",
    CRAN = "",
    root = root,
    stringsAsFactors = FALSE
  )
  class(res) <- c("urlchecker_db", "check_url_db", "data.frame")

  expect_no_warning(suppressMessages(url_update(root, results = res)))
  expect_snapshot(url_update(root, results = res))
  expect_equal(readBin(file.path(root, file), "raw", n = 100L), raw_pdf)
})
