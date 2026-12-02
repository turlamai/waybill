#lang scribble/manual

@title{Waybill}
@author{TurLamAI}
@defmodule[waybill]

Waybill receives and verifies update artifacts using authenticated metadata
supplied by the caller. The initial API is unpublished and under validation.

@section{API}

@tt{download-artifact!} accepts an HTTPS URL and destination.
@tt{receive-artifact!} accepts an input port and destination. Both require
@tt{#:size}, @tt{#:sha256}, and @tt{#:maximum-bytes}. Optional keywords
include @tt{#:validate}, @tt{#:on-progress}, @tt{#:progress-every}, @tt{#:stall-timeout-seconds},
and @tt{#:total-timeout-seconds}. Both return the destination on success.
The receive operation does not close the caller's input port.
The progress interval is a positive byte count or false for the default
(approximately one percent of the signed artifact size, at least one byte).
Progress reports zero initially and the final byte count on completion.

@tt{verify-artifact!} accepts a path, expected size and hexadecimal SHA-256,
and optional @tt{#:validate}. The validation callback receives the file path;
returning false or raising rejects the artifact. The callback must not modify
the file. Download and receive publish only after verification.

@section{Responsibility}

The caller authenticates feed bytes and chooses artifacts. Products and
platform adapters own installation, restart and recovery.
