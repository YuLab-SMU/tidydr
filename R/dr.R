##' dimensional reduction
##' 
##' This function call the user-provided function ('fun') to 
##' perform dimensional reduction on the input data ('data')
##' @title dr
##' @param data input data
##' @param fun function to perform dimensional reduction
##' @param ... additional parameters passed to 'fun'
##' @return a DrResult object, which contains 'data' (original data), 'drdata'
##' (coordination after dimensionality reduction), 'eigenvalue' (the eigenvalues
##' returned by the method), 'eigenvalue_type' (their meaning: `"sdev"` for
##' standard deviations, `"variance"` for variance-scale eigenvalues, or `NULL`
##' when there are no eigenvalues or their meaning is unknown), 'stress'
##' (evaluate the effect of dimensionality reduction), 'sample_info'
##' (method-specific additional information, see Details) and 'method' (name of
##' the dimensionality reduction function).
##' @details
##' `method` records the name of the dimensionality reduction function, e.g.
##' `"prcomp"`. `eigenvalue_type` records the scale of `eigenvalue` so that
##' callers do not have to guess it: `"sdev"` means standard deviations (as in
##' `prcomp()` and `princomp()`, where variance explained is
##' `eigenvalue^2 / sum(eigenvalue^2)`) and `"variance"` means variance-scale
##' eigenvalues (as returned by `pcoa()` and the `eig` field of other methods).
##'
##' `sample_info` is an optional list that a `dr_extract()` method may return
##' alongside the coordinates. It is meant to carry method-specific, per-sample
##' information (e.g. local density, k-nearest-neighbour indices or cluster
##' labels). Every element of `sample_info` that holds one value per sample -- a
##' vector or factor of length `nrow(data)` -- is merged into the data.frame
##' returned by [fortify()], using the element name as the column name, so that
##' it can be mapped in `autoplot()`. Elements that do not hold one value per
##' sample, and elements whose name is already taken by a coordinate or a
##' metadata column, are not merged and a warning is issued. None of the
##' `dr_extract()` methods shipped with the package returns a `sample_info`
##' element, so `sample_info` is `NULL` unless a custom `dr_extract()` method
##' supplies one.
##' @importFrom rlang env_name
##' @export
##' @examples
##' x = dr(iris[,1:4], prcomp)
##' autoplot(x, aes(color=.group), metadata=iris$Species)
##' @author Guangchuang Yu
dr <- function(data, fun, ...) {
    validate_dr_data(data)
    where <- env_name(environment(fun = fun))
    where <- sub(".*:", "", where)
    method <- dr_method_name(substitute(fun), fun)
    res <- as.dr(fun, data, where=where, ...)
    res$method <- method
    res
}

## Best-effort name of the dimensionality reduction function. `expr` is the
## unevaluated `fun` argument of dr(): a call such as `prcomp` or
## `stats::prcomp` gives a usable name directly. When dr() is invoked through
## do.call() (e.g. from dr_compare()), the expression is the function object
## itself, so fall back to locating the function by identity in its environment.
dr_method_name <- function(expr, fun) {
    nm <- NULL
    if (is.symbol(expr)) {
        nm <- as.character(expr)
    } else if (is.call(expr)) {
        txt <- paste(deparse(expr), collapse = "")
        if (grepl("^[A-Za-z0-9._]+:::?[A-Za-z0-9._]+$", txt)) {
            nm <- sub("^[A-Za-z0-9._]+:::?", "", txt)
        }
    }
    if (is.null(nm) || !nzchar(nm)) {
        nm <- dr_fun_name(fun)
    }
    nm
}

dr_fun_name <- function(fun) {
    if (!is.function(fun)) return(NA_character_)
    env <- environment(fun)
    if (is.null(env)) return(NA_character_)
    for (nm in ls(env, all.names = TRUE)) {
        obj <- tryCatch(get(nm, envir = env, inherits = FALSE),
                        error = function(e) NULL)
        if (is.function(obj) && identical(obj, fun)) return(nm)
    }
    NA_character_
}

## Internal input contract check for `dr()`.
## Not exported: it exists to fail fast with a tidydr-flavoured message
## instead of leaking an obscure error from the downstream method.
##
## Accepted inputs: numeric matrix, numeric data.frame, and 'dist' objects.
## Note that `is.vector(as.dist(x))` and `is.matrix(as.dist(x))` are both FALSE,
## so 'dist' objects must be recognised explicitly (via `inherits()`).
validate_dr_data <- function(data) {
    if (is.null(data)) {
        stop("`dr()`: 'data' must not be NULL. ",
             "Please supply a numeric matrix, a numeric data.frame, ",
             "or a distance object (see `as.dist()`).", call. = FALSE)
    }

    if (inherits(data, "dist")) {
        check_finite_dr_data(data)
        return(invisible(TRUE))
    }

    if (is.data.frame(data)) {
        if (ncol(data) < 1) {
            stop("`dr()`: 'data' must have at least one column.", call. = FALSE)
        }
        num <- vapply(data, is.numeric, logical(1))
        if (!all(num)) {
            stop("`dr()`: all columns of 'data' must be numeric. ",
                 "Non-numeric column(s): ", paste(names(data)[!num], collapse = ", "), ". ",
                 "Please select the numeric columns (e.g. `iris[, 1:4]`) ",
                 "or encode them numerically before calling `dr()`.",
                 call. = FALSE)
        }
        check_finite_dr_data(data)
        return(invisible(TRUE))
    }

    if (is.matrix(data)) {
        if (!is.numeric(data)) {
            stop("`dr()`: 'data' must be a numeric matrix, but a matrix of mode '",
                 mode(data), "' was supplied.", call. = FALSE)
        }
        if (ncol(data) < 1) {
            stop("`dr()`: 'data' must have at least one column.", call. = FALSE)
        }
        check_finite_dr_data(data)
        return(invisible(TRUE))
    }

    if (is.vector(data) && is.atomic(data)) {
        hint <- if (is.numeric(data)) {
            paste0("If 'data' is a vector of distances, convert it with `as.dist()`; ",
                   "otherwise, provide a numeric matrix or data.frame ",
                   "for dimensionality reduction.")
        } else {
            "Please provide a numeric matrix or data.frame for dimensionality reduction."
        }
        stop("`dr()`: 'data' must be a matrix, data.frame or 'dist' object, ",
             "not a bare vector. ", hint, call. = FALSE)
    }

    stop("`dr()`: unsupported 'data' type (",
         paste(class(data), collapse = "/"), "). ",
         "Please supply a numeric matrix, a numeric data.frame, ",
         "or a distance object (see `as.dist()`).", call. = FALSE)
}

## Reject missing / non-finite values early, with a message that tells the
## user what to do instead of forwarding e.g. prcomp's "infinite or missing
## values in 'x'".  Handles data.frame column-by-column to avoid a full copy.
check_finite_dr_data <- function(data) {
    if (is.data.frame(data)) {
        ok <- vapply(data, function(x) !anyNA(x) && all(is.finite(x)), logical(1))
    } else {
        ok <- !anyNA(data) && all(is.finite(data))
    }
    if (!all(ok)) {
        stop("`dr()`: 'data' contains missing (NA/NaN) or infinite (Inf) values. ",
             "Please handle missing values (e.g. impute or drop them) ",
             "before calling `dr()`.", call. = FALSE)
    }
    invisible(TRUE)
}

as.dr <- function(fun, data, where, ...) {
    res <- fun(data, ...)
    class(res) <- c(where, class(res))
    dr_result <- dr_extract(res)
    drdata <- dr_result$drdata
    if (is.null(drdata)) {
        stop("dr_extract() could not extract DR coordinates from the result of 'fun'. ",
             "This method may not be supported. See available_methods() for supported methods, ",
             "or implement a custom dr_extract method for this result class.")
    }
    ## `drdata` is a data.frame on every path shipped with the package, but a
    ## hand-written `dr_extract()` method may return a plain numeric matrix.
    ## Normalise it: `fortify()` is a ggplot2 generic and must return a
    ## data.frame, so a matrix must not leak into the `drdata` slot. Anything
    ## else is rejected with a tidydr-flavoured message rather than a cryptic
    ## `colnames<-` error.
    if (!is.data.frame(drdata)) {
        if (!is.matrix(drdata) || !is.numeric(drdata)) {
            stop("dr_extract() must return 'drdata' as a data.frame or a numeric matrix, but got ",
                 class(drdata)[1L], ". See `?dr_extract` for the contract.")
        }
        drdata <- as.data.frame(drdata)
    }
    ## `seq_len(ncol(drdata))`, not `seq_along(drdata)`: on a matrix `seq_along()`
    ## counts *elements* (n * k), not columns, so `colnames<-` would fail with
    ## "length of 'dimnames' [2] not equal to array extent".
    colnames(drdata) <- paste0("Dim", seq_len(ncol(drdata)))
    eigenvalue <- dr_result$eigenvalue
    eigenvalue_type <- dr_result$eigenvalue_type
    if (!is.null(eigenvalue_type) &&
        (!is.character(eigenvalue_type) || length(eigenvalue_type) != 1L ||
         is.na(eigenvalue_type) || !nzchar(eigenvalue_type))) {
        stop("dr_extract() must return 'eigenvalue_type' as a single ",
             "non-empty character string or NULL. See `?dr` for the known ",
             "values.", call. = FALSE)
    }
    stress <- dr_result$stress
    # minimal information for dimensional reduction
    # need to incorporate more useful info.
    structure(
        list(data = data,
            drdata = drdata,
            eigenvalue = eigenvalue,
            eigenvalue_type = eigenvalue_type,
            stress = stress,
            sample_info = dr_result$sample_info,
            method = NA_character_,
            .call = match.call(expand.dots=TRUE)
        ),
        class = "DrResult"
    )
}

##' @method print DrResult
##' @importFrom utils head
##' @export
print.DrResult <- function (x, ...) {
    if (!is.null(x$eigenvalue)) {
        cat(sprintf("Eigen value (1, .., p=%d):\n", length(x$eigenvalue)))
        print(x$eigenvalue, ...)
    }
    if (!is.null(x$stress)) {
        cat(sprintf("Stress: %s\n", x$stress))
    }
    d <- dim(x$drdata)
    cat(sprintf("\nDimensionality reduction (n x k) = (%d x %d):\n", d[1], d[2]))
    print(head(x$drdata), ...)

    invisible(x)
}
