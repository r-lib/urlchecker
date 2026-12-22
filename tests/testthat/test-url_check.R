# These tests talk only to a local webfakes server, so they need no internet
# access.

test_that("url_check() reports nothing for a working URL", {
  skip_on_cran()

  web <- local_url_server()
  db <- local_url_db(web$url("/ok"))

  res <- url_check(tempdir(), db = db, progress = FALSE)

  expect_s3_class(res, "urlchecker_db")
  expect_equal(NROW(res), 0)
})

test_that("url_check() reports a broken (404) URL", {
  skip_on_cran()

  web <- local_url_server()
  bad <- web$url("/notfound")
  db <- local_url_db(bad)

  res <- url_check(tempdir(), db = db, progress = FALSE, fail = FALSE)

  expect_equal(NROW(res), 1)
  expect_equal(res$URL, bad)
  expect_equal(res$Status, "404")
  # Nothing to suggest for a plain 404.
  expect_equal(res$New, "")
})

test_that("url_check() errors by default when a URL is flagged", {
  skip_on_cran()

  web <- local_url_server()
  bad <- web$url("/notfound")

  # The default printer reads the source file, so the flagged URL must live in
  # a real file on disk.
  root <- withr::local_tempdir()
  writeLines(paste("url:", bad), file.path(root, "URLS.txt"))
  db <- local_url_db(bad)

  # The default `fail = TRUE` throws after printing the report, so CI/CD
  # workflows get a non-zero exit status.
  expect_error(
    suppressMessages(url_check(root, db = db, progress = FALSE)),
    "invalid URL"
  )

  # A clean database does not error even with the default.
  ok <- local_url_db(web$url("/ok"))
  expect_no_error(
    url_check(root, db = ok, progress = FALSE)
  )
})

test_that("url_check() falls back to GET when HEAD fails (#15)", {
  skip_on_cran()

  web <- local_url_server()
  # /getonly serves 200 on GET but 404 on HEAD; the checker should retry with
  # GET and not flag it. Check both code paths, since only the parallel one is
  # used by default.
  db <- local_url_db(web$url("/getonly"))

  serial <- url_check(
    tempdir(),
    db = db,
    parallel = FALSE,
    progress = FALSE,
    fail = FALSE
  )
  parallel <- url_check(
    tempdir(),
    db = db,
    parallel = TRUE,
    progress = FALSE,
    fail = FALSE
  )

  expect_equal(NROW(serial), 0)
  expect_equal(NROW(parallel), 0)
})

test_that("url_check() suggests the new location for a 301 redirect", {
  skip_on_cran()

  web <- local_url_server()
  moved <- web$url("/moved")
  db <- local_url_db(moved)

  res <- url_check(tempdir(), db = db, progress = FALSE, fail = FALSE)

  expect_equal(NROW(res), 1)
  expect_equal(res$URL, moved)
  expect_equal(res$New, web$url("/ok"))
})

test_that("url_check() extracts URLs from the package when db is NULL", {
  skip_on_cran()
  skip_if_not(nzchar(Sys.which("pandoc")), "pandoc is not available")
  skip_if_not_installed("knitr")

  web <- local_url_server()
  ok <- web$url("/ok")

  # Both the DESCRIPTION URL and the vignette URL resolve to the local server,
  # so extraction (sources + Rmd vignettes) followed by checking finds no
  # problems.
  root <- local_pkg(desc_url = ok, vignette_url = ok)

  res <- suppressMessages(url_check(root, progress = FALSE))

  expect_s3_class(res, "urlchecker_db")
  expect_equal(NROW(res), 0)
})

test_that("url_check() unpacks and checks a source package tarball", {
  skip_on_cran()
  skip_if_not(nzchar(Sys.which("pandoc")), "pandoc is not available")
  skip_if_not_installed("knitr")

  web <- local_url_server()
  ok <- web$url("/ok")
  bad <- web$url("/notfound")

  # The DESCRIPTION URL is fine; the vignette URL is broken, so the check on the
  # unpacked tarball should report exactly the vignette URL.
  root <- local_pkg(desc_url = ok, vignette_url = bad)
  tarball <- local_package_tarball(root)

  res <- suppressMessages(url_check(tarball, progress = FALSE, fail = FALSE))

  expect_s3_class(res, "urlchecker_db")
  expect_equal(res$URL, bad)
  # `root` points into the extracted sources, so the sources are still readable.
  expect_true(file.exists(file.path(res$root[[1]], "DESCRIPTION")))
})

test_that("url_check() errors on a tarball that is not a package", {
  # A tarball with a single top-level directory but no DESCRIPTION.
  dir <- withr::local_tempdir()
  notpkg <- file.path(dir, "notpkg")
  dir.create(notpkg)
  writeLines("nothing to see here", file.path(notpkg, "hello.txt"))
  tarball <- file.path(dir, "notpkg.tar.gz")
  withr::with_dir(dir, utils::tar(tarball, "notpkg", compression = "gzip"))

  # The message reports the tarball path (temp dir, not under the working
  # directory); scrub its directory so the snapshot is reproducible.
  expect_snapshot(
    url_check(tarball),
    error = TRUE,
    transform = function(x) {
      gsub("Tarball '.*[/\\\\](notpkg.tar.gz)'", "Tarball '\\1'", x)
    }
  )
})

test_that("url_check() scans a non-package directory", {
  skip_on_cran()

  web <- local_url_server()
  ok <- web$url("/ok")
  bad <- web$url("/notfound")

  # A plain directory (no DESCRIPTION) holding an HTML file. HTML extraction
  # needs only xml2, no pandoc/quarto.
  skip_if_not_installed("xml2")
  root <- withr::local_tempdir()
  writeLines(
    sprintf(
      "<html><body><a href='%s'>ok</a><a href='%s'>bad</a></body></html>",
      ok,
      bad
    ),
    file.path(root, "page.html")
  )

  res <- suppressMessages(url_check(root, progress = FALSE, fail = FALSE))

  expect_s3_class(res, "urlchecker_db")
  expect_equal(res$URL, bad)
  expect_equal(res$From[[1]], "page.html")
})

test_that("url_check() checks a single file", {
  skip_on_cran()
  skip_if_not_installed("xml2")

  web <- local_url_server()
  bad <- web$url("/notfound")

  root <- withr::local_tempdir()
  file <- file.path(root, "page.html")
  writeLines(
    sprintf("<html><body><a href='%s'>bad</a></body></html>", bad),
    file
  )

  res <- suppressMessages(url_check(file, progress = FALSE, fail = FALSE))

  expect_equal(res$URL, bad)
  # The single-file root is the file's directory, so `From` is the basename.
  expect_equal(res$From[[1]], "page.html")
  expect_equal(res$root[[1]], normalizePath(root, winslash = "/"))
})

test_that("url_check() accepts a mix of files and directories", {
  skip_on_cran()
  skip_if_not_installed("xml2")

  web <- local_url_server()
  bad1 <- web$url("/notfound")

  root <- withr::local_tempdir()
  sub <- file.path(root, "docs")
  dir.create(sub)
  loose <- file.path(root, "loose.html")
  writeLines(
    sprintf("<html><body><a href='%s'>b</a></body></html>", bad1),
    loose
  )
  writeLines(
    sprintf("<html><body><a href='%s'>b</a></body></html>", bad1),
    file.path(sub, "nested.html")
  )

  res <- suppressMessages(url_check(
    c(loose, sub),
    progress = FALSE,
    fail = FALSE
  ))

  # Same broken URL from both inputs; `From` lists both, relative to the common
  # root directory.
  expect_equal(res$URL, bad1)
  expect_setequal(res$From[[1]], c("loose.html", "docs/nested.html"))
  expect_equal(res$root[[1]], normalizePath(root, winslash = "/"))
})

test_that("url_check() validates its arguments", {
  expect_error(url_check(1), "`path` must be a character vector")
  expect_error(url_check(".", db = 1), "`db` must be a data frame")
  expect_error(url_check(".", parallel = "yes"), "`parallel` must be")
  expect_error(url_check(".", progress = NA), "`progress` must be")
  expect_error(url_check(".", fail = 1), "`fail` must be")
})

test_that("url_check() checks with a browser-like User-Agent like CRAN (#26)", {
  skip_on_cran()

  web <- local_url_server()
  # This URL 403s the bare "curl" default UA but is fine for a browser-like one,
  # like the servers reported in #26. url_check() sends CRAN's User-Agent, so it
  # must not be flagged.
  db <- local_url_db(web$url("/needs-browser-ua"))

  res <- url_check(tempdir(), db = db, progress = FALSE, fail = FALSE)

  expect_equal(NROW(res), 0)
})

test_that("url_check() honors _R_CHECK_URLS_CURL_USER_AGENT_ (#26)", {
  skip_on_cran()

  web <- local_url_server()
  bad <- web$url("/needs-browser-ua")
  db <- local_url_db(bad)

  # A user-set User-Agent wins over the CRAN default; a non-browser one is
  # rejected (403), proving the env var reaches the request. Disable the
  # status-ignore list so the 403 is still reported (it is ignored by default).
  withr::local_envvar(
    `_R_CHECK_URLS_CURL_USER_AGENT_` = "curl/8",
    `_R_CHECK_URLS_HTTP_STATUS_IGNORE_REGEXP_` = "^$"
  )
  res <- url_check(tempdir(), db = db, progress = FALSE, fail = FALSE)

  expect_equal(NROW(res), 1)
  expect_equal(res$URL, bad)
  expect_equal(res$Status, "403")
})

test_that("url_check() ignores CRAN's ignored HTTP status codes by default", {
  skip_on_cran()

  web <- local_url_server()
  # A non-browser User-Agent makes /needs-browser-ua return 403, which CRAN
  # (and now url_check()) ignores by default, so it must not be flagged.
  db <- local_url_db(web$url("/needs-browser-ua"))

  withr::local_envvar(`_R_CHECK_URLS_CURL_USER_AGENT_` = "curl/8")
  res <- url_check(tempdir(), db = db, progress = FALSE, fail = FALSE)

  expect_equal(NROW(res), 0)
})

test_that("url_check() honors a user-set status-ignore regexp", {
  skip_on_cran()

  web <- local_url_server()
  bad <- web$url("/needs-browser-ua")
  db <- local_url_db(bad)

  # A user-set regexp that does not match 403 wins over the default, so the
  # 403 is reported again.
  withr::local_envvar(
    `_R_CHECK_URLS_CURL_USER_AGENT_` = "curl/8",
    `_R_CHECK_URLS_HTTP_STATUS_IGNORE_REGEXP_` = "429"
  )
  res <- url_check(tempdir(), db = db, progress = FALSE, fail = FALSE)

  expect_equal(NROW(res), 1)
  expect_equal(res$Status, "403")
})

test_that("url_check() works serially and in parallel", {
  skip_on_cran()

  web <- local_url_server()
  db <- local_url_db(c(web$url("/ok"), web$url("/notfound")))

  serial <- url_check(
    tempdir(),
    db = db,
    parallel = FALSE,
    progress = FALSE,
    fail = FALSE
  )
  parallel <- url_check(
    tempdir(),
    db = db,
    parallel = TRUE,
    progress = FALSE,
    fail = FALSE
  )

  expect_equal(serial$URL, web$url("/notfound"))
  expect_equal(parallel$URL, web$url("/notfound"))
})

test_that("url_check() checks a PDF with embedded nuls without warnings (#57)", {
  skip_on_cran()
  skip_if_not(nzchar(Sys.which("pdftohtml")), "pdftohtml is not available")
  skip_if_not_installed("xml2")

  web <- local_url_server()
  bad <- web$url("/notfound")

  header <- c(
    charToRaw("%PDF-1.4\n%"),
    as.raw(c(0xe2, 0xe3, 0xcf, 0xd3, 0x00, 0x0a))
  )
  stream_bytes <- c(
    charToRaw("BT /F1 12 Tf 72 705 Td (link) Tj ET\n"),
    as.raw(c(0x25, 0x00, 0x0a))
  )
  objs <- list(
    charToRaw("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"),
    charToRaw("2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n"),
    charToRaw(paste0(
      "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] ",
      "/Resources << /Font << /F1 6 0 R >> >> ",
      "/Annots [4 0 R] /Contents 5 0 R >>\nendobj\n"
    )),
    charToRaw(sprintf(
      paste0(
        "4 0 obj\n<< /Type /Annot /Subtype /Link /Rect [50 690 200 730] ",
        "/A << /S /URI /URI (%s) >> >>\nendobj\n"
      ),
      bad
    )),
    c(
      charToRaw(sprintf(
        "5 0 obj\n<< /Length %d >>\nstream\n",
        length(stream_bytes)
      )),
      stream_bytes,
      charToRaw("endstream\nendobj\n")
    ),
    charToRaw(paste0(
      "6 0 obj\n<< /Type /Font /Subtype /Type1 ",
      "/BaseFont /Helvetica >>\nendobj\n"
    ))
  )
  body <- header
  offsets <- integer(length(objs))
  for (i in seq_along(objs)) {
    offsets[i] <- length(body)
    body <- c(body, objs[[i]])
  }
  xref_pos <- length(body)
  xref_lines <- c(
    sprintf("xref\n0 %d\n0000000000 65535 f \n", length(objs) + 1L),
    vapply(offsets, function(o) sprintf("%010d 00000 n \n", o), "")
  )
  trailer <- sprintf(
    "trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n",
    length(objs) + 1L,
    xref_pos
  )
  raw_pdf <- c(
    body,
    charToRaw(paste(xref_lines, collapse = "")),
    charToRaw(trailer)
  )

  dir <- withr::local_tempdir()
  pdf_path <- file.path(dir, "test.pdf")
  writeBin(raw_pdf, pdf_path)

  expect_no_warning(
    expect_error(
      suppressMessages(url_check(pdf_path, progress = FALSE)),
      "invalid URL"
    )
  )
})
