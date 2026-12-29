# Changelog

## Unreleased

- Add exact references. `AshVersions.Ref` names one version by type, key, version and content hash, with strict string
  and map forms. The registry gains `ref/2` (make one from a record), `resolve/2` (the version it names, as the viewer)
  and `dependencies/3` (whether each thing a record references is pinned, unpinned, unreadable or missing).
- An entry's `references` may return `AshVersions.Ref`s beside `{kind, name}`. A header still lists every reference as
  `{kind, name}`.
- Clear every `mix hex.audit` advisory: lock ash 3.39.1 and the packages it forces (EEF-CVE-2026-126333, EEF-CVE-2026-135701, EEF-CVE-2026-137159, EEF-CVE-2026-140867, EEF-CVE-2026-140436).
- Lock ash 3.43.2, which clears the advisories `mix hex.audit` reports against 3.42.1.
- First extraction, from a host application where it had been the version pages' framework:
  - `AshVersions.Registry`: a behaviour a host module `use`s, declaring its entries and how it
    resolves the tenant, the doors, who published and labels. The reads are discovery, `get`,
    `previous`, the header, who published, `used_by`, the semantic diff, validation and the
    lifecycle.
  - `AshVersions.Artifact`, `AshVersions.Differ` and `AshVersions.Change`.
  - `AshVersions.TemporalHistory`: every version of a temporal record through as-of reads.
- An entry's `door` has no default. A column-scoped type is `scope: {:attribute, name}`.
