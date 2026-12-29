defmodule AshVersions do
  @moduledoc """
  Versions of Ash records.

    * `AshVersions.Registry`: a registry of versioned artifacts. Each type is declared
      once (`AshVersions.Artifact`) and gets discovery, a header, a semantic diff
      (`AshVersions.Differ`, `AshVersions.Change`) and validation, every read made as the
      viewer.
    * `AshVersions.Ref`: an exact reference to one version, made and resolved by the
      registry.
    * `AshVersions.TemporalHistory`: every version of a temporal record, recovered
      through ordinary as-of reads.
  """
end
