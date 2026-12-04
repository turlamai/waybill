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
For HTTPS downloads only, @tt{#:trusted-ca-file} accepts a PEM root
certificate file in place of the default trust roots. Certificate and
hostname verification remain mandatory and trust is scoped to one download.
The standalone command @tt{raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES}
also accepts trailing @tt{--ca-file PEM_FILE}. The digest and size still
require independently authenticated metadata.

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

@section{Update channels}

@tt{waybill/channel} exports @tt{valid-update-channel?} and
@tt{channel-accepts-version?}. The former returns a boolean for the symbols
@tt{stable}, @tt{beta}, and @tt{dev}. The latter validates the channel and
SemVer string, then evaluates the existing Rivet/Glaze channel policy.
Stable accepts releases, beta also accepts beta prerelease identifiers,
and dev accepts all valid versions. Build metadata does not affect channel
eligibility. The caller still chooses the desired channel and authenticates
feed metadata before using the policy. SemVer validation remains in Keel.
