# Signed consumer update fixture

The `waybill-test/signed-consumer-update-flow.rkt` regression composes the
public envelope, selection, transfer and persistent installation APIs in
one deterministic consumer-like workflow. Test-only signing keys and
in-memory artifact bodies avoid external infrastructure.

It exercises rejection before payload parsing, product identity and rollout
eligibility, architecture selection, digest and artifact signature failures,
preservation of existing candidates, failed-health rollback, restart failure
after commit and explicit reconciliation of the surviving installation.

The fixture deliberately retains product-owned metadata parsing and trust
policy at the adapter boundary. It is not a Glaze or Rivet wire-format parity
test and does not exercise real network transport, native installers,
process interruption or production signing credentials. Those remain
separate acceptance gates.

For focused integration regression without a network or a consumer
checkout, see `waybill-test/waybill-consumer-transfer-contract.rkt`.
It verifies product-owned error translation by structured reason,
read-only signature callback ordering, exact callback exception identity,
progress before rejection, destination preservation and cancellation.
