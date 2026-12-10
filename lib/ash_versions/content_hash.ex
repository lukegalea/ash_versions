# SPDX-FileCopyrightText: 2026 ash_versions contributors <https://github.com/lukegalea/ash_versions>
#
# SPDX-License-Identifier: MIT

defmodule AshVersions.ContentHash do
  @moduledoc """
  Computing and re-checking the content hash a version was stamped with.

  `compute/1` is the one way versions hash their content: Jason encoding
  followed by a SHA-256, lowercase hex. Key order is not canonicalised —
  a stored hash depends on the key order the record carried when it was
  stamped, and re-computing against a reordered map would read as drift
  that never happened.
  """

  @doc """
  The SHA-256 of the Jason encoding of `content`, lowercase hex, no prefix.
  """
  @doc since: "0.3.0"
  @spec compute(map()) :: String.t()
  def compute(content) when is_map(content) do
    :crypto.hash(:sha256, Jason.encode!(content)) |> Base.encode16(case: :lower)
  end

  @doc """
  The problems with a record whose stamped content hash no longer matches
  what its `over` fields now hash to. `{:ok, []}` when the stored hash is
  the hash of the current fields; `{:ok, [problem]}` naming the fields,
  otherwise.
  """
  @doc since: "0.3.0"
  @spec problems(record :: map() | struct(), hash :: atom(), over :: [atom()]) ::
          {:ok, [String.t()]}
  def problems(record, hash, over) do
    stored = Map.get(record, hash)
    current = compute(Map.take(from_struct_map(record), over))

    if stored == current do
      {:ok, []}
    else
      {:ok, ["the stored hash no longer matches #{inspect(over)}"]}
    end
  end

  defp from_struct_map(%{__struct__: _} = record), do: Map.from_struct(record)
  defp from_struct_map(record), do: record
end
