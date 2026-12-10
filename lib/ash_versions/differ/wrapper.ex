# SPDX-FileCopyrightText: 2026 ash_versions contributors <https://github.com/lukegalea/ash_versions>
#
# SPDX-License-Identifier: MIT

defmodule AshVersions.Differ.Wrapper do
  @moduledoc """
  Wrap a package's differ into a host `AshVersions.Differ`: the host
  labels the aspects in its own catalogue's words, the package owns the
  comparison. Written for hosts that would otherwise copy the same
  `aspects/0` + `diff/3` glue around every package differ.

      use AshVersions.Differ.Wrapper,
        diff: AshMdm.Mapping.Diff,
        aspects: [target: dgettext_noop("artifacts", "Target"),
                  fields: dgettext_noop("artifacts", "Fields")]

  Options:

    * `:diff` — the comparison. A module means its `diff/2` (called with
      the older and the newer version); a fun is called the same way,
      `fun(old, new)`.
    * `:aspects` — the labelled aspect list, returned from `aspects/0`
      exactly as given.
    * `:map` — an optional fun applied to each change map before it
      becomes a `Change`, for a package whose subject needs rendering in
      the host's words.

  The package's diff may return a bare list of change maps, or
  `{:ok, changes}` / `{:error, reason}`. Either way `diff/3` turns each
  change into an `AshVersions.Change` (`AshVersions.Change.from/1`) and
  returns `{:ok, [Change.t()]}`, or passes the `{:error, reason}` through.
  """

  alias AshVersions.Change

  defmacro __using__(opts) do
    quote do
      alias AshVersions.Differ.Wrapper, as: WrapperImpl

      @behaviour AshVersions.Differ

      @impl true
      def aspects, do: unquote(Keyword.fetch!(opts, :aspects))

      @impl true
      def diff(old, new, _opts) do
        WrapperImpl.wrap(
          unquote(Keyword.fetch!(opts, :diff)),
          unquote(Keyword.get(opts, :map)),
          old,
          new
        )
      end
    end
  end

  @doc false
  @spec wrap(module() | (term(), term() -> term()), (term() -> term()) | nil, term(), term()) ::
          {:ok, [Change.t()]} | {:error, term()}
  def wrap(diff, map, old, new) do
    raw =
      if is_atom(diff) and not is_boolean(diff), do: diff.diff(old, new), else: diff.(old, new)

    case raw do
      changes when is_list(changes) ->
        {:ok, to_changes(changes, map)}

      {:ok, changes} when is_list(changes) ->
        {:ok, to_changes(changes, map)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp to_changes(changes, nil), do: Enum.map(changes, &Change.from/1)
  defp to_changes(changes, map), do: Enum.map(changes, fn change -> Change.from(map.(change)) end)
end
