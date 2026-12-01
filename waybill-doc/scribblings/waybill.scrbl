#lang scribble/manual

@title{Waybill}
@author{TurLamAI}

Waybill is a Racket package scaffold for downloading and validating software
update artifacts. Rivet and Glaze are its intended first consumers.

@defmodule[waybill]

@section{Package status}

The collection loads and has no public bindings yet.

@section{Responsibility}

The planned library accepts a selected artifact from its caller and delivers
a local file after transfer and validation. The calling framework owns feed
authentication and artifact selection. Products and platform adapters own
installation, restart and recovery.
