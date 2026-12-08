#lang racket/base
(require "commands.rkt")
(define status (run-cli (current-command-line-arguments)))
(when (exact-integer? status) (exit status))
