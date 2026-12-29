# AshVersions

<!-- package-card:overview:start -->

List, compare and check the versions of your Ash records as the person viewing them, including every past version of a temporal record.

- **Status:** early. 0.1.0, git only, no release tag. ash_enterprise uses it for its version pages.
- **On the [spectrum](https://github.com/lukegalea/ash_enterprise/blob/main/docs/manifesto/08-models-observe-declarations-decide.md#the-spectrum):** underneath it: every rung uses this. It reads and compares versions. It decides nothing and calls no model.
- **Where it fits:** [the domain map](https://github.com/lukegalea/ash_enterprise/blob/main/docs/DOMAIN-MAP.md).

<!-- package-card:overview:end -->

It has two parts.

- **A version registry** (`AshVersions.Registry`). Declare each versioned resource once, as an
  `AshVersions.Artifact`: which attribute is the version, how a version finds its predecessor, its lifecycle, its
  content hash, what it references, how it is checked and how two versions are compared. From that entry the type gets
  discovery, a header, a semantic diff and validation. Every read goes through the resource's own policies, and
  anything that could not be read, compared or checked says so. It is never shown as unchanged or valid.
- **Temporal history** (`AshVersions.TemporalHistory`). Ash reads a temporal resource at one instant. A version's
  period is half-open, so its neighbours are one as-of read away, and `versions/3` walks both ways from the versions
  you hold until history starts, ends or has a gap.

## The idea in thirty seconds

```elixir
defmodule MyApp.Versions do
  use AshVersions.Registry

  @impl true
  def artifacts do
    [
      %AshVersions.Artifact{
        type: :process,
        label: "Process definition",
        resource: MyApp.Processes.Definition,
        identity: :key,
        version: :version,
        lineage: [key: :key, order: :version],
        lifecycle: {:status, %{draft: :draft, published: :current, retired: :past}},
        scope: :tenant,
        content_hash: :content_hash,
        published: [:publish],
        differ: MyApp.Versions.ProcessDiffer,
        door: :signed_in
      }
    ]
  end

  @impl true
  def tenant(actor), do: actor.organization_id

  @impl true
  def open?(door, actor), do: MyApp.Doors.open?(door, actor)

  @impl true
  def publisher(entry, record, actor), do: MyApp.Audit.who_published(entry, record, actor)

  @impl true
  def translate(label), do: Gettext.dgettext(MyAppWeb.Gettext, "versions", label)
end

entry = MyApp.Versions.fetch(:process)
{:ok, v2} = MyApp.Versions.get(entry, id, actor)
MyApp.Versions.diff(entry, MyApp.Versions.previous(entry, v2, actor), v2, actor: actor)
#=> {:changes, [%AshVersions.Change{aspect: :routing, kind: :changed, ...}]}
```

## Exact references

`AshVersions.Ref` names one version: its type, key, version and, when the type keeps one, content hash. It has a string
and a map form for storage.

```elixir
{:ok, ref} = MyApp.Versions.ref(entry, v2)
AshVersions.Ref.to_string(ref)
#=> "process:intake@2#9f86d0"

{:ok, ref} = AshVersions.Ref.parse("process:intake@2#9f86d0")
MyApp.Versions.resolve(ref, actor)
#=> {:ok, record}, or :unreadable, :missing, :content_mismatch, ...

MyApp.Versions.dependencies(entry, v2, actor)
#=> {:ok, [%{reference: %AshVersions.Ref{type: "decision", ...}, status: :pinned, reason: nil},
#          %{reference: {:decision, "triage"}, status: :unpinned, reason: :name_only}]}
```

An entry's `references` may return exact refs, `{kind, name}` pairs, or a mix. Only `{:ok, record}` from `resolve/2`
is the version that was pinned, and only `status: :pinned` is a pinned dependency.

## Installation

Use it from git. It has no release tag.

```elixir
def deps do
  [
    {:ash_versions, github: "lukegalea/ash_versions"}
  ]
end
```

It needs Elixir 1.20 or later and Ash 3.39 or later. The registry works on any Ash data layer. Temporal history needs
a data layer that supports temporal resources (`AshPostgres` on PostgreSQL 18 or later, or `Ash.DataLayer.Ets`).

## Works with

<!-- package-card:works-with:start -->

| With | You get | How it arrives | Where they join |
|---|---|---|---|
| `ash_bpmn` | A semantic diff of two process definition versions, wrapped for the registry. | joined by the host, or by the other package | [code](lib/ash_versions/differ/wrapper.ex) |
| `ash_decisions` | A semantic diff of two decision versions. | joined by the host, or by the other package | [code](lib/ash_versions/differ/wrapper.ex) |
| `ash_compliance` | A semantic diff of two rule set versions. | joined by the host, or by the other package | [code](lib/ash_versions/differ/wrapper.ex) |
| `ash_mdm` | A semantic diff of two schema mapping versions. | joined by the host, or by the other package | [code](lib/ash_versions/differ/wrapper.ex) |

<!-- package-card:works-with:end -->

## What it adds

<!-- package-card:surfaces:start -->

| Surface | Kind |
|---|---|
| [`use AshVersions.Registry`](lib/ash_versions/registry.ex) | behaviour: discovery, header, diff, validation |
| [`AshVersions.Artifact`](lib/ash_versions/artifact.ex) | struct: one versioned type |
| [`AshVersions.Ref`](lib/ash_versions/ref.ex) | struct: an exact reference to one version, with string and map forms |
| [`AshVersions.Differ` and `Differ.Wrapper`](lib/ash_versions/differ.ex) | behaviour for comparing two versions |
| [`AshVersions.TemporalHistory.versions/3`](lib/ash_versions/temporal_history.ex) | function: every version of a temporal record |
| [`AshVersions.ContentHash`](lib/ash_versions/content_hash.ex) | compute and re-check a version's content hash |
| [`AshVersions.Pins`](lib/ash_versions/pins.ex) | whether a set of version pins still holds |

<!-- package-card:surfaces:end -->

## See it working

<!-- package-card:journeys:start -->

A worked example that CI runs: [`test/ash_versions/registry_test.exs`](test/ash_versions/registry_test.exs).

<!-- package-card:journeys:end -->

## What it does not do

<!-- package-card:limits:start -->

- It has no pages. Your app renders the header, the diff and the validation.
- It does not check at compile time that the attributes an entry names exist.
- It follows a record's direct dependencies only, and compares the content hash a row was stamped with without computing it again.
- Temporal history reads once per version, up to 50 by default in each direction, and needs a single-column primary key.
- The package's tests run on ETS, not on PostgreSQL.

<!-- package-card:limits:end -->

## Guides

- [A version registry](documentation/tutorials/a-version-registry.md): declare entries and write differs.
- [Temporal history](documentation/tutorials/temporal-history.md): walk the versions of a temporal record.
- [Usage rules](usage-rules.md): for agents and people writing code against the package.

## Contributing

[CONTRIBUTING.md](https://github.com/lukegalea/ash_versions/blob/main/CONTRIBUTING.md) lists what CI runs. Report security problems as [SECURITY.md](https://github.com/lukegalea/ash_versions/blob/main/SECURITY.md) says.

## Licence

MIT. See [LICENSE](https://github.com/lukegalea/ash_versions/blob/main/LICENSE).
