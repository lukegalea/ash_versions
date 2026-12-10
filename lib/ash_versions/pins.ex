# SPDX-FileCopyrightText: 2026 ash_versions contributors <https://github.com/lukegalea/ash_versions>
#
# SPDX-License-Identifier: MIT

defmodule AshVersions.Pins do
  @moduledoc """
  Whether a set of version pins still holds.

  Hosts pin the versions an artifact was confirmed or computed against (a
  confirmation pin, a crosswalk pin). A pin set is stale when the world has
  moved: any pinned key is missing from the current versions, or sits at
  another version there.

  A pin map is `%{optional(key) => version}`; `current` is the map of
  versions now in force. An empty pin set is stale: nothing was pinned, so
  nothing holds the record in place.
  """

  @typedoc since: "0.3.0"
  @type pins :: %{optional(key) => version}
  @typedoc since: "0.3.0"
  @type key :: term()
  @typedoc since: "0.3.0"
  @type version :: term()

  @doc """
  `true` when the pins no longer hold against `current`: the pin set is
  empty, a pinned key is absent from `current`, is at another version
  there, or was pinned at `nil`.
  """
  @doc since: "0.3.0"
  @spec stale?(pins(), map()) :: boolean()
  def stale?(pins, current)

  def stale?(pins, _current) when map_size(pins) == 0, do: true

  def stale?(pins, current) do
    Enum.any?(pins, fn {key, version} ->
      is_nil(version) or not Map.has_key?(current, key) or current[key] != version
    end)
  end
end
