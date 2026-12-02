#lang racket/base
(require "commands.rkt")
(run-cli (current-command-line-arguments))
