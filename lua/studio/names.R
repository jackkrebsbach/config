# Finds real mistakes in R code: names that don't exist, packages that aren't
# installed, arguments a function doesn't take and code that can't be read.
options(keep.source = TRUE, warn = -1)

base_packages <- c("base", "stats", "utils", "graphics", "grDevices", "methods", "datasets", "tools", "parallel", "grid", "splines", "stats4", "compiler", "tcltk")
tidy_packages <- c("dplyr", "tidyr", "ggplot2", "tibble", "purrr")
quoting <- c("quote", "bquote", "substitute", "expression", "missing", "rm", "help", "example", "setRefClass", "alist", "vignette", "demo", "body<-")
plain <- c("local", "data.frame", "stopifnot", "replicate", "system.time", "test_that", "cbind", "rbind", "withr", "it", "describe")
known <- c(".", "...", ".data", ".env", ".x", ".y", ".N", ".SD", ".SDcols", ".I", ".GRP", ".BY", "self", "private", "super", "params", ".Generic", ".Class", ".Method", ".Random.seed", ".Last.value", 
  "starts_with", "ends_with", "contains", "matches", "everything", "all_of", "any_of", "last_col", "num_range", "where", "one_of")
dynamic <- c("attach", "load", "sys.source", "list2env", "load_all", "sourceCpp", "cppFunction", "source_python", "read_chunk", "source", "tar_load", "tar_load_everything", "loadd", "import_from", "expose_stan_functions", "cpp_source", "cpp_function")
data_args <- c("data", ".data", "newdata")

start_names <- new.env()
for (at in rev(search()[-1])) for (name in ls(at, all.names = TRUE)) start_names[[name]] <- sub("^package:", "", at)

quiet <- function(code) suppressWarnings(suppressMessages(tryCatch(code, error = function(e) NULL)))
bare <- function(text) if (startsWith(text, "`") || startsWith(text, "\"") || startsWith(text, "'")) substr(text, 2, nchar(text) - 1) else text

# What a package makes available.
packages <- new.env()
stamp <- function(name) file.mtime(file.path(system.file(package = name), "Meta", "package.rds"))
package <- function(name) {
  if (!is.null(packages[[name]])) return(packages[[name]])
  if (!nzchar(system.file(package = name))) return(NULL)
  space <- quiet(loadNamespace(name))
  if (is.null(space)) return(list(unclear = TRUE))
  # Some packages, such as tidyverse, bring others along when they are attached.
  before <- search()
  if (exists(".onAttach", space, inherits = FALSE) && !paste0("package:", name) %in% before) quiet(library(name, character.only = TRUE, quietly = TRUE))
  new <- setdiff(search(), before)
  for (at in new) detach(at, character.only = TRUE)
  depends <- gsub("\\s*\\(.*?\\)|\\s", "", strsplit(paste0("", packageDescription(name)$Depends), ",")[[1]])
  names <- new.env()
  lazy <- if (name != "base") getNamespaceInfo(space, "lazydata")
  for (export in c(getNamespaceExports(space), if (!is.null(lazy)) ls(lazy, all.names = TRUE))) names[[export]] <- TRUE
  packages[[name]] <- list(names = names, stamp = stamp(name), with = setdiff(c(depends, sub("^package:", "", new)), c("R", name, base_packages[1:7], "")))
  packages[[name]]
}

installed <- NULL
source_of <- function(name) {
  if (is.null(installed)) {
    installed <<- new.env()
    paths <- list.files(.libPaths(), full.names = TRUE)
    first <- match(c("dplyr", "ggplot2", "tidyr", "purrr", "readr", "stringr", "tibble", "lubridate", "forcats", "data.table"), basename(paths))
    for (path in paths[unique(c(first[!is.na(first)], seq_along(paths)))]) {
      if (basename(path) %in% base_packages) next
      for (export in quiet(readRDS(file.path(path, "Meta", "nsInfo.rds"))$exports)) installed[[export]] <- c(installed[[export]], basename(path))
    }
    for (name in base_packages[-(1:7)]) for (export in quiet(getNamespaceExports(name))) installed[[export]] <- c(installed[[export]], name)
  }
  found <- installed[[name]]
  if (length(found) == 1 || length(found) && found[1] %in% c(tidy_packages, "readr", "stringr", "lubridate", "forcats", "data.table")) found[1]
}

# Whether a function looks at its arguments as code instead of values.
quotes_code <- function(fn, home) {
  names <- character()
  look <- function(x) {
    if (is.call(x)) {
      name <- if (is.name(x[[1]])) as.character(x[[1]]) else if (is.call(x[[1]]) && length(x[[1]]) == 3) as.character(x[[1]][[3]])[1] else ""
      if (home %in% base_packages && name %in% c("deparse", "deparse1") && length(x) > 1 && is.call(x[[2]]) && identical(x[[2]][[1]], quote(substitute))) return()
      if (name == "{" && length(x) == 2 && is.call(x[[2]]) && identical(x[[2]][[1]], quote(`{`))) name <- "enquo"
      names <<- c(names, name)
    }
    if (is.call(x) || is.pairlist(x) || is.expression(x)) for (part in as.list(x)) if (!missing(part)) look(part)
  }
  look(body(fn))
  any(c("substitute", "enquo", "enquos", "enexpr", "enexprs", "ensym", "ensyms", "quos", "exprs", "inject") %in% names) ||
    "match.call" %in% names && any(c("eval", "eval.parent", "eval_tidy", "eval_bare") %in% names)
}

rules <- new.env()
rule <- function(name, from) {
  key <- paste0(from, "::", name)
  if (!is.null(rules[[key]])) return(rules[[key]])
  fn <- quiet(if (from == "base") get(name, baseenv()) else getExportedValue(from, name))
  home <- if (is.function(fn) && !is.null(environment(fn))) environmentName(topenv(environment(fn))) else from
  out <- list(checks = "all", formals = NULL, home = home)
  if (name %in% quoting) out$checks <- "none"
  else if (is.function(fn) && !is.primitive(fn)) {
    out$formals <- names(formals(fn))
    if (name %in% plain || startsWith(name, "expect_")) out$checks <- "all"
    else if (isS4(fn) || inherits(fn, "S7_generic")) out$checks <- "first"
    else if ("UseMethod" %in% all.names(body(fn))) {
      space <- asNamespace(home)
      methods <- c(ls(space, pattern = paste0("^", gsub("([.])", "\\\\.", name), "\\."), all.names = TRUE))
      if (quotes_code(fn, home) || any(vapply(methods, function(m) { m <- get(m, space); is.function(m) && !is.primitive(m) && quotes_code(m, home) }, NA))) out$checks <- "first"
    } else if (quotes_code(fn, home)) out$checks <- "none"
  }
  rules[[key]] <- out
  out
}

# Which parameter each argument goes to. NA means the function has none for it.
fit <- function(formals, given) {
  out <- rep(NA_character_, length(given))
  dots <- match("...", formals, nomatch = length(formals) + 1)
  exact <- nzchar(given) & given %in% setdiff(formals, "...")
  out[exact] <- given[exact]
  for (i in which(nzchar(given) & !exact)) {
    hit <- setdiff(formals[seq_len(dots - 1)], c(out, "..."))
    hit <- hit[startsWith(hit, given[i])]
    if (length(hit) == 1) out[i] <- hit
  }
  left <- setdiff(formals[seq_len(dots - 1)], out)
  open <- which(!nzchar(given))
  n <- min(length(left), length(open))
  out[open[seq_len(n)]] <- left[seq_len(n)]
  if (dots <= length(formals)) out[is.na(out)] <- "..."
  out
}

check <- function(blocks, path) {
  found <- list()
  report <- function(line, col, end_line, end_col, level, message) found[[length(found) + 1]] <<- list(line, col, end_line, end_col, level, message)
  top <- new.env(parent = emptyenv())
  later <- list()
  attached <- character()
  unclear <- FALSE
  lacking <- FALSE

  attach_package <- function(name) {
    if (name %in% c(attached, base_packages[1:7])) return(TRUE)
    info <- package(name)
    if (is.null(info)) return(FALSE)
    if (isTRUE(info$unclear)) { unclear <<- TRUE; return(TRUE) }
    attached <<- c(attached, name)
    for (other in info$with) attach_package(other)
    TRUE
  }
  from_package <- function(name) attached[vapply(attached, function(p) !is.null(packages[[p]]$names[[name]]), NA)]
  exists_somewhere <- function(name) !is.null(start_names[[name]]) || length(from_package(name)) > 0

  if (nzchar(path)) {
    root <- dirname(path)
    while (!file.exists(file.path(root, "DESCRIPTION")) && dirname(root) != root) root <- dirname(root)
    inside <- substring(path, nchar(root) + 2)
    if (file.exists(file.path(root, "DESCRIPTION")) && grepl("^(R|tests)/", inside)) {
      files <- list.files(file.path(root, "R"), "\\.[Rr]$", full.names = TRUE)
      if (startsWith(inside, "tests/")) {
        attach_package("testthat")
        files <- c(files, list.files(file.path(root, "tests", "testthat"), "^(helper|setup).*\\.[Rr]$", full.names = TRUE))
      }
      for (file in setdiff(files, path)) for (name in names_in(readLines(file))) top[[name]] <- TRUE
      wants <- quiet(parseNamespaceFile(basename(root), dirname(root)))
      for (import in wants$imports) if (length(import) == 1) attach_package(import) else for (name in import[[2]]) top[[name]] <- TRUE
      depends <- quiet(read.dcf(file.path(root, "DESCRIPTION"), "Depends")[1])
      for (name in setdiff(gsub("\\s*\\(.*?\\)|\\s", "", strsplit(paste0("", depends), ",")[[1]]), c("R", "NA", ""))) attach_package(name)
    }
  }

  for (block in blocks) {
    lines <- block$lines
    rest <- NULL
    parsed <- tryCatch(parse(text = lines, keep.source = TRUE), error = function(e) conditionMessage(e))
    place <- if (is.character(parsed)) regmatches(parsed, regexec("<text>:(\\d+):(\\d+): ([^\n]*)", parsed))[[1]]
    if (is.character(parsed) && !length(place)) unclear <- TRUE
    else if (is.character(parsed)) {
      row <- min(as.integer(place[2]), length(lines))
      message <- sub("unexpected INCOMPLETE_STRING", "this quote isn't closed", place[4])
      if (grepl("end of input", message)) {
        row <- max(which(grepl("\\S", lines)), 1)
        message <- "something isn't closed"
        col <- nchar(lines[row], "bytes")
        report(block$start + row - 1, max(col - 1, 0), block$start + row - 1, col, 1, message)
      } else {
        col <- nchar(substr(lines[row], 1, as.integer(place[3])), "bytes")
        report(block$start + row - 1, max(col - 1, 0), block$start + row - 1, col, 1, message)
      }
      # The part above the mistake can still be checked.
      keep <- row - 1
      while (keep > 0 && row - keep < 200 && is.character(parsed)) {
        parsed <- tryCatch(parse(text = lines[seq_len(keep)], keep.source = TRUE), error = function(e) "")
        keep <- keep - 1
      }
      rest <- lines[-seq_len(keep + 1)]
      if (is.character(parsed)) rest <- lines
    }
    data <- if (!is.character(parsed) && length(parsed)) getParseData(parsed)
    if (!is.null(data)) {
      data <- data[data$token != "COMMENT", ]
      token <- data$token; text <- data$text; terminal <- data$terminal
      here <- match(data$parent, data$id, nomatch = 0L)
      # Comments at the end hang on a parent that isn't there.
      tree <- split(seq_along(token), factor(here, levels = 0:length(token)))
      kids <- function(i) tree[[i + 1]]
      bytes <- function(row, col) nchar(substr(lines[row], 1, col), "bytes")
      say <- function(i, message, level = 2) {
        report(block$start + data$line1[i] - 1, bytes(data$line1[i], data$col1[i] - 1), block$start + data$line2[i] - 1, bytes(data$line2[i], data$col2[i]), level, message)
      }
      word <- function(i) if (nchar(text[i])) bare(text[i]) else bare(getParseText(data, data$id[i]))

      # A single name or string inside an expression.
      only <- function(i) {
        while (!terminal[i]) { k <- kids(i); if (length(k) != 1) return(0L); i <- k }
        i
      }
      assigns <- function(k) {
        if (length(k) != 3) return(NULL)
        if (token[k[2]] == "LEFT_ASSIGN" && text[k[2]] != ":=" || token[k[2]] == "EQ_ASSIGN") list(to = k[1], from = k[3], far = text[k[2]] == "<<-")
        else if (token[k[2]] == "RIGHT_ASSIGN") list(to = k[3], from = k[1], far = text[k[2]] == "->>")
      }
      # What is known about a value that gets a name.
      value <- function(i, scope) {
        k <- kids(i)
        if (length(k) == 1 && !terminal[k]) return(value(k, scope))
        if (length(k) && token[k[1]] %in% c("FUNCTION", "'\\\\'")) {
          inner <- text[within(i)]
          args <- vapply(k[token[k] == "SYMBOL_FORMALS"], word, "")
          return(list(checks = if (any(inner %in% c("substitute", "enquo", "enquos", "ensym", "ensyms", "enexpr", "enexprs", "match.call", "quos", "exprs")) || grepl("\\{\\s*\\{[^{}]*\\}\\s*\\}", getParseText(data, data$id[i]))) "none" else "all", formals = args, home = "here"))
        }
        if (length(k) == 3 && token[k[2]] %in% c("NS_GET", "NS_GET_INT")) return(rule(word(k[3]), word(k[1])))
        # What a function made by another one does with its arguments isn't known.
        if (length(k) > 2 && token[k[2]] == "'('" && !terminal[k[1]]) return(list(checks = "none", formals = NULL, home = "made"))
        TRUE
      }
      within <- function(i) { out <- i; at <- i; while (length(at)) { at <- unlist(tree[at + 1], use.names = FALSE); out <- c(out, at) }; out }

      keep_name <- function(scope, name, what) {
        old <- scope[[name]]
        both <- c(if (is.list(old)) old$formals, if (is.list(what)) what$formals)
        scope[[name]] <- if (is.null(old) || identical(old, what)) what
          else if (is.list(old) && is.list(what) && old$checks == "all" && what$checks == "all" && !"..." %in% both) list(checks = "all", formals = NULL, home = "here")
          else if (is.list(old) || is.list(what)) list(checks = "none", formals = NULL, home = "made")
          else TRUE
      }
      # Everything that gets a name in this piece of code.
      define <- function(i, scope) {
        k <- kids(i)
        if (!length(k)) return()
        if (token[k[1]] %in% c("FUNCTION", "'\\\\'")) return(far_names(i))
        set <- assigns(k)
        if (!is.null(set)) {
          to <- only(set$to)
          if (to && token[to] %in% c("SYMBOL", "STR_CONST")) keep_name(if (set$far) top else scope, word(to), value(set$from, scope))
        }
        if (token[k[1]] == "SYMBOL" && token[i] == "forcond" || token[i] == "forcond") for (j in k[token[k] == "SYMBOL"]) scope[[word(j)]] <- TRUE
        if (length(k) == 3 && text[k[2]] %in% c("%<-%", "%->%")) for (j in within(i)) if (token[j] == "SYMBOL") scope[[word(j)]] <- TRUE
        if (length(k) > 2 && token[k[2]] == "'('" && !terminal[k[1]]) {
          f <- kids(k[1])
          f <- if (length(f)) word(f[length(f)]) else ""
          first <- if (length(k) > 3) only(k[3]) else 0L
          if (f %in% c("assign", "delayedAssign", "makeActiveBinding", "setGeneric", "exists", "get0") && first && token[first] == "STR_CONST") scope[[word(first)]] <- TRUE
          else if (f == "data") {
            wanted <- unlist(lapply(k[-1], function(j) if ((j <- only(j)) && token[j] %in% c("SYMBOL", "STR_CONST")) word(j)))
            into <- new.env()
            quiet(utils::data(list = wanted, package = c(attached, base_packages[1:7]), envir = into))
            for (name in c(wanted, ls(into))) scope[[name]] <- TRUE
          } else if (f == "use_vars") for (j in within(i)) scope[[word(j)]] <- TRUE
          else if (f %in% c("foreach", "with_mocked_bindings", "local_mocked_bindings")) for (j in k[token[k] == "SYMBOL_SUB"]) scope[[word(j)]] <- TRUE
        }
        for (j in k) if (!terminal[j]) define(j, scope)
      }
      far_names <- function(i) for (j in within(i)) if (token[j] %in% c("LEFT_ASSIGN", "RIGHT_ASSIGN") && text[j] %in% c("<<-", "->>")) {
        to <- only(assigns(kids(here[j]))$to)
        if (to && token[to] %in% c("SYMBOL", "STR_CONST")) keep_name(top, word(to), TRUE)
      }

      lookup <- function(name, scope) {
        while (!identical(scope, emptyenv())) {
          if (!is.null(scope[[name]])) return(scope[[name]])
          scope <- parent.env(scope)
        }
      }
      use <- function(i, scope, fn = FALSE) {
        name <- word(i)
        if (unclear || name %in% known || grepl("^\\.\\.\\d+$", name) || !is.null(lookup(name, scope)) || exists_somewhere(name)) return()
        later[[length(later) + 1]] <<- list(
          name = name, line = block$start + data$line1[i] - 1, col = bytes(data$line1[i], data$col1[i] - 1), end_line = block$start + data$line2[i] - 1, end_col = bytes(data$line2[i], data$col2[i]),
          fn = fn, now = identical(scope, top)
        )
      }

      call_to <- function(i, scope, vars, piped) {
        k <- kids(i)
        f <- kids(k[1])
        inner <- k[-c(1, 2, length(k))]
        what <- list(checks = "all", formals = NULL, home = "here")
        name <- ""
        if (length(f) == 1 && token[f] %in% c("SYMBOL_FUNCTION_CALL", "STR_CONST")) {
          name <- word(f)
          use(f, scope, TRUE)
          mine <- lookup(name, scope)
          from <- from_package(name)
          if (is.list(mine)) what <- mine
          else if (length(from) || !is.null(start_names[[name]])) {
            if (!length(from)) from <- intersect(start_names[[name]], base_packages)
            all <- lapply(from, function(p) rule(name, p))
            if (length(all)) what <- all[[which.min(match(vapply(all, `[[`, "", "checks"), c("none", "first", "all")))]]
            if (length(unique(vapply(all, `[[`, "", "home"))) > 1 || !is.null(mine)) what$formals <- NULL
          } else if (is.null(mine)) what$checks <- "none"
        } else if (length(f) == 3 && token[f[2]] %in% c("NS_GET", "NS_GET_INT")) {
          name <- word(f[3])
          space(f)
          info <- package(word(f[1]))
          what <- if (is.null(info) || isTRUE(info$unclear)) list(checks = "none", home = "") else rule(name, word(f[1]))
        } else {
          walk(k[1], scope, vars)
          if (length(f) == 3 && token[f[2]] %in% c("'$'", "'@'")) { if (word(f[3]) == "methods") return(); what$home <- "method" }
        }

        # Sort the arguments.
        args <- list(); now <- list(name = "", at = 0L, sub = 0L)
        for (j in inner) {
          if (token[j] == "','") { args[[length(args) + 1]] <- now; now <- list(name = "", at = 0L, sub = 0L) }
          else if (token[j] %in% c("SYMBOL_SUB", "STR_CONST", "NULL_CONST") && terminal[j]) { now$name <- word(j); now$sub <- j }
          else if (token[j] != "EQ_SUB") now$at <- j
        }
        if (length(inner)) args[[length(args) + 1]] <- now
        first <- if (length(args) && args[[1]]$at) only(args[[1]]$at) else 0L

        if (name %in% c("library", "require", "use", "p_load", "shelf", "pkg_attach", "pkg_attach2")) {
          if (any(vapply(args, function(a) a$name %in% c("character.only", "char"), NA))) unclear <<- TRUE
          else for (a in if (name %in% c("library", "require", "use")) args[seq_len(min(1, length(args)))] else args) {
            j <- if (a$at) only(a$at) else 0L
            if (j && token[j] %in% c("SYMBOL", "STR_CONST") && a$name %in% c("", "package") && !attach_package(word(j))) {
              lacking <<- TRUE
              if (name == "library") say(j, paste0("`", word(j), "` is not installed"))
            }
          }
          return()
        }
        if (name %in% dynamic || name == "assign" && !(first && token[first] == "STR_CONST") || name %in% c("eval", "evalq") && any(text[within(i)] == "parse")) {
          file <- if (name == "source" && first && token[first] == "STR_CONST") Filter(file.exists, c(file.path(dirname(path), word(first)), path.expand(word(first))))[1]
          if (name == "source" && length(file) && !is.na(file)) {
            text_of <- quiet(readLines(file))
            for (n in names_in(text_of)) top[[n]] <- TRUE
            for (n in packages_in(text_of)) attach_package(n)
          } else unclear <<- TRUE
        }

        given <- c(if (piped) "", vapply(args, function(a) a$name, ""))
        empty <- vapply(args, function(a) !a$at && !a$sub, NA)
        to <- if (!is.null(what$formals)) fit(what$formals, given) else rep("", length(given))
        spread <- any(vapply(args, function(a) a$at && (j <- only(a$at)) && text[j] == "...", NA)) || any(text[within(i)] == "!!!")
        if (!is.null(what$formals) && !spread && !any(empty) && !unclear && !identical(what$checks, "none")) for (n in which(is.na(to))) {
          a <- n - piped
          if (a < 1) next
          if (args[[a]]$sub) say(args[[a]]$sub, paste0("`", name, "` has no argument `", args[[a]]$name, "`"))
          else { say(args[[a]]$at, paste0("`", name, "` takes only ", length(what$formals), " argument", if (length(what$formals) != 1) "s")); break }
        }
        formula <- any(vapply(args, function(a) a$at && any(token[kids(a$at)] == "'~'"), NA))
        for (n in seq_along(args)) {
          a <- args[[n]]
          if (!a$at) next
          goes <- to[n + piped]
          if (n + piped == 1 && name %in% c(".Call", ".External", ".External2", ".C", ".Fortran")) next
          named <- goes %in% data_args || is.null(what$formals) && a$name %in% data_args
          values <- switch(what$checks,
            all = !(identical(goes, "...") && !what$home %in% c(base_packages, "here", "method") && !name %in% plain && !startsWith(name, "expect_")) && !(identical(goes, "...") && what$home == "here" && nzchar(name)),
            first = n + piped == 1 || !is.null(what$formals) && identical(goes, what$formals[1]),
            none = FALSE)
          if (formula && what$home != "here") values <- FALSE
          if (values || named) walk(a$at, scope, vars)
          # Names in there may be columns, but functions still have to exist.
          else if (what$home %in% c(base_packages, tidy_packages, "lattice", "data.table", "here", "made") && !name %in% quoting && !"dbplyr" %in% attached) walk(a$at, scope, FALSE)
        }
      }
      space <- function(k) {
        name <- word(k[1])
        if (name == "") return()
        info <- package(name)
        if (is.null(info)) return(say(k[1], paste0("`", name, "` is not installed")))
        if (!isTRUE(info$unclear) && token[k[2]] == "NS_GET" && is.null(info$names[[word(k[3])]]) && is.null(quiet(getExportedValue(name, word(k[3])))) && name != "base")
          say(k[3], paste0("`", name, "` has no `", word(k[3]), "`"))
      }

      walk <- function(i, scope, vars = TRUE, piped = FALSE) {
        if (terminal[i]) { if (vars && token[i] == "SYMBOL") use(i, scope); return() }
        k <- kids(i)
        if (!length(k)) return()
        tk <- token[k]
        if (tk[1] %in% c("FUNCTION", "'\\\\'")) {
          inner <- new.env(parent = scope)
          if (identical(scope, top)) inner$` deferred` <- TRUE
          for (j in k[tk == "SYMBOL_FORMALS"]) inner[[word(j)]] <- TRUE
          for (j in k[!terminal[k]]) define(j, inner)
          for (j in k[!terminal[k]]) walk(j, inner, vars)
          return()
        }
        if ("'~'" %in% tk || "'?'" %in% tk || length(tk) == 3 && tk[2] == "LEFT_ASSIGN" && text[k[2]] == ":=") return()
        if (length(tk) >= 3 && tk[2] == "'('" && !terminal[k[1]]) return(call_to(i, scope, vars, piped))
        if (length(tk) == 3 && tk[2] %in% c("NS_GET", "NS_GET_INT")) return(space(k))
        if (length(tk) >= 3 && tk[2] %in% c("'$'", "'@'")) return(walk(k[1], scope, vars))
        if (length(tk) >= 3 && tk[2] == "'['" && any(c("data.table", "igraph") %in% attached)) {
          for (j in k[!terminal[k]]) walk(j, scope, vars && j == k[1])
          return()
        }
        if (length(tk) == 3 && tk[2] %in% c("SPECIAL", "PIPE")) {
          op <- text[k[2]]
          if (tk[2] == "SPECIAL") use(k[2], scope, TRUE)
          if (op %in% c("%<-%", "%->%")) return(walk(k[if (op == "%<-%") 3 else 1], scope, vars))
          walk(k[1], scope, vars)
          if (op == "%$%") return()
          pipe <- op %in% c("|>", "%>%", "%<>%", "%T>%", "%!>%")
          # A dot of its own takes the place of the first argument.
          dot <- pipe && op != "|>" && any(vapply(kids(k[3]), function(j) (j <- only(j)) && text[j] == ".", NA))
          return(walk(k[3], scope, vars, piped = pipe && !dot))
        }
        set <- assigns(k)
        if (!is.null(set)) {
          walk(set$from, scope, vars)
          to <- only(set$to)
          if (!to) {
            # names(x)[2] <- "b" changes an x that has to be there.
            at <- set$to
            while (!terminal[at]) {
              inside <- kids(at)
              if (length(inside) > 3 && token[inside[2]] == "'('") { at <- inside[3]; next }
              if (length(inside) > 3 && token[inside[2]] %in% c("'['", "LBB") && !"data.table" %in% attached) for (j in inside[-1]) if (!terminal[j]) walk(j, scope, vars)
              at <- inside[1]
              if (token[at] == "'('") break
            }
            if (token[at] == "SYMBOL" && vars) use(at, scope)
          }
          return()
        }
        for (j in k) walk(j, scope, vars)
      }

      for (i in kids(0)) {
        k <- kids(i)
        if (terminal[i] && token[i] != "SYMBOL") next
        set <- assigns(k)
        if (is.null(set)) { define(i, top); walk(i, top) }
        else {
          define(set$from, top)
          walk(i, top)
          to <- only(set$to)
          if (to && token[to] %in% c("SYMBOL", "STR_CONST")) keep_name(top, word(to), value(set$from, top))
        }
      }
    }
    for (name in names_in(rest)) top[[name]] <- TRUE
    for (name in packages_in(rest)) attach_package(name)
  }

  # Scripts in one folder often load each other.
  is_script <- grepl("\\.[Rr]$", path)
  beside <- NULL
  nearby <- function() {
    if (is.null(beside)) beside <<- unlist(lapply(setdiff(list.files(dirname(path), "\\.[Rr]$", full.names = TRUE), path), function(file) names_in(quiet(readLines(file)))))
    beside
  }
  for (use in later) {
    somewhere <- !is.null(top[[use$name]]) || exists_somewhere(use$name)
    if (somewhere && !use$now || use$fn && lacking) next
    if (!somewhere && is_script && use$name %in% nearby()) next
    from <- if (use$fn && !somewhere) source_of(use$name)
    report(use$line, use$col, use$end_line, use$end_col, 2, paste0("`", use$name, "` is not defined", if (somewhere) " yet", if (!is.null(from)) paste0(" · library(", from, ")")))
  }
  found
}

# Names given in code that is only read as text.
names_in <- function(lines) {
  if (!length(lines)) return(character())
  left <- regmatches(lines, gregexpr("[A-Za-z.][A-Za-z0-9._]*`?\\s*(<<?-|=(?!=))", lines, perl = TRUE))
  right <- regmatches(lines, gregexpr("->>?\\s*[A-Za-z.][A-Za-z0-9._]*", lines))
  generic <- regmatches(lines, gregexpr("(?<=setGeneric\\([\"'])[^\"']+|(?<=`)%[^%]*%(?=`\\s*(<-|=))", lines, perl = TRUE))
  c(gsub("`?\\s*(<<?-|=)$", "", unlist(left)), gsub("^->>?\\s*", "", unlist(right)), unlist(generic))
}
packages_in <- function(lines) {
  if (!length(lines)) return(character())
  unique(unlist(regmatches(lines, gregexpr("(?<=library\\(|require\\()[\"']?[A-Za-z0-9.]+", lines, perl = TRUE)))) |> gsub(pattern = "[\"']", replacement = "")
}

serve <- function() {
  input <- file("stdin", "r")
  repeat {
    head <- readLines(input, 1)
    if (!length(head)) return()
    path <- readLines(input, 1, encoding = "UTF-8")
    blocks <- list()
    repeat {
      size <- as.integer(strsplit(readLines(input, 1), " ")[[1]])
      if (!size[2]) break
      blocks[[length(blocks) + 1]] <- list(start = size[1], lines = readLines(input, size[2], encoding = "UTF-8"))
    }
    # A package that was installed again needs a fresh start.
    for (name in ls(packages)) if (!identical(packages[[name]]$stamp, stamp(name))) return()
    for (at in quiet(check(blocks, path))) cat("@", at[[1]], at[[2]], at[[3]], at[[4]], at[[5]], gsub("\n", " ", at[[6]]), "\n")
    cat("@done", head, "\n")
    flush(stdout())
  }
}
if (!interactive() && identical(commandArgs(TRUE), "serve")) serve()
