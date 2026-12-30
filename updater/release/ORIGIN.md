# Release v1 source

The runtime files and package manifest are adapted from [anomalyco/hex at f4bc07a](https://github.com/anomalyco/hex/tree/f4bc07ab94ece0a5987a44f877b0221257cfa4b5/vendor/release) under the [MIT license](LICENSE). The upstream [integration guide](https://github.com/anomalyco/hex/blob/f4bc07ab94ece0a5987a44f877b0221257cfa4b5/vendor/release/README.md) and [decision fixtures](https://github.com/anomalyco/hex/tree/f4bc07ab94ece0a5987a44f877b0221257cfa4b5/vendor/release/testdata) remain at that revision.

WLKR.SI includes the runtime only, strips comments and compiles the package in the studio Blood 0.0.26 workspace. Download and staging also bind the selected channel, following the stricter check in [Spaceman](https://github.com/anomalyco/spaceman/tree/7531275a82a8ecf67191fc8f15075f5bdd4297cb). Its [MIT notice](LICENSE.spaceman) is included. The transport exposes the exact fetched manifest and SHA-256 so the host can remember accepted sequences. Two additional faults name stale feeds and stable downgrades.

Studio identities, guarded checks and presentation live in [host](../host). The Worker and Node client implement the public protocol independently. They do not contain Anomaly service code or connect to an Anomaly distribution account.

## Knell copy

Knell includes the Mac client from WLKR.SI Release v0.0.1 at `d02918f785f5494c0ecb58ffad747171c15ed709`. The [host](../host) directory is unchanged. This copy adds `release.restore` in [promote.blood](src/promote.blood). It exchanges the two bundles back when an applied update does not open. The rest of the runtime is unchanged.
