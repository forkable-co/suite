# Releasing the suite umbrella chart

The umbrella is versioned on its own semver line. A tag publishes the chart to
`oci://ghcr.io/forkable-co/charts/suite`.

**Prerequisite:** the subchart versions pinned in `charts/suite/Chart.yaml` must
already be published to `oci://ghcr.io/forkable-co/charts` (id0, gateway, grid0,
word0). Bump those pins when the apps release.

```sh
helm dependency build charts/suite      # pulls the subcharts
helm lint charts/suite --set seed.adminPassword=x
git tag v0.1.0 && git push origin v0.1.0
```

The release workflow packages `charts/suite` and pushes it to OCI, then cuts the
GitHub release. (No image — this repo ships only the chart.)
