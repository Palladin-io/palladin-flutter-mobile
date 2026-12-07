# Signature suite v1 fixture

`registry.json` and `vectors.json` are byte-identical to
`contracts/signature-suite/v1/` in `Palladin-io/palladin-protocol` at commit
`d8cf7a32d3eccfbcb28d510813cc19b45b3305b4` (palladin-protocol PR #18).

SHA-256:
- `registry.json`: `4f60fc5aeeb877bf092baba3cb9bb3b702f93583e9aa6a4c8fd3598354675126`
- `vectors.json`: `f890dc345f922ca57c34f37fea0bd8559a9e3c3825e6bdd8b751cfbc28767b26`

All keys and signatures are synthetic public test material, except
`compositeKnownAnswer`, which is copied from RFC 10073 Appendix E. Update the
protocol fixture first, then vendor the same bytes here.
