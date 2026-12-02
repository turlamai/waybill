#lang racket/base
(require "commands.rkt")
;; Package-wide raco test runs this inert test submodule instead of the CLI.
(module+ test (void))
(run-cli (current-command-line-arguments))
