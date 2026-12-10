defmodule AshVersions.Change do
  @moduledoc """
  One semantic change between two versions of an artifact.

    * `aspect`: what kind of thing changed, one of the differ's `aspects/0`
      (`:routing`, `:fields`, `:cases`).
    * `kind`: `:added`, `:removed` or `:changed`.
    * `subject`: the named thing within the aspect (a step's id, a field's
      name), or `nil` when the aspect is a single value.
    * `option`: for `:changed`, which property of the subject changed, or `nil`.
    * `from` / `to`: the old and new value, already put into words or plain data
      the page can print. A value the differ could not read is `:unread`.
  """

  @derive {Jason.Encoder, only: [:aspect, :kind, :subject, :option, :from, :to]}
  @enforce_keys [:aspect, :kind]
  defstruct [:aspect, :kind, :subject, :option, :from, :to]

  @type t :: %__MODULE__{
          aspect: atom(),
          kind: :added | :removed | :changed,
          subject: String.t() | nil,
          option: String.t() | nil,
          from: term(),
          to: term()
        }

  @doc """
  The changes between two maps of named subjects (`%{name => value}`) under
  `aspect`: added and removed names, and, for a name in both, each property
  (`option`) whose value differs. Values that are maps are compared property by
  property; any other value is compared whole.
  """
  @spec keyed(atom(), map(), map()) :: [t()]
  def keyed(aspect, old, new) do
    names = old |> Map.keys() |> Kernel.++(Map.keys(new)) |> Enum.uniq() |> Enum.sort()

    Enum.flat_map(names, fn name ->
      case {Map.fetch(old, name), Map.fetch(new, name)} do
        {:error, {:ok, value}} ->
          [%__MODULE__{aspect: aspect, kind: :added, subject: to_string(name), to: value}]

        {{:ok, value}, :error} ->
          [%__MODULE__{aspect: aspect, kind: :removed, subject: to_string(name), from: value}]

        {{:ok, same}, {:ok, same}} ->
          []

        {{:ok, from}, {:ok, to}} ->
          properties(aspect, to_string(name), from, to)
      end
    end)
  end

  @doc "A change of a single value under `aspect`, or none when it is equal."
  @spec value(atom(), term(), term(), String.t() | nil) :: [t()]
  def value(aspect, from, to, subject \\ nil)
  def value(_aspect, same, same, _subject), do: []

  def value(aspect, from, to, subject),
    do: [%__MODULE__{aspect: aspect, kind: :changed, subject: subject, from: from, to: to}]

  @doc """
  The change in the rendered length of a subject between two versions:
  one `:changed` change carrying the two `String.length/1` values under
  `option: "length"`, or none when the lengths are equal. For aspects
  that differ only by how much text they hold, where a per-property
  comparison of content is not what a reader needs.
  """
  @doc since: "0.3.0"
  @spec length(atom(), term(), term(), String.t() | nil) :: [t()]
  def length(aspect, from, to, subject \\ nil) do
    value(aspect, String.length(from), String.length(to), subject)
    |> Enum.map(&%{&1 | option: "length"})
  end

  @doc """
  A change in `AshVersions.Change` shape: a `Change` passes through; a map
  or a struct carrying the `Change` field names (`aspect`, `kind`,
  `subject`, `option`, `from`, `to`) becomes one.
  """
  @doc since: "0.3.0"
  @spec from(t() | map()) :: t()
  def from(%__MODULE__{} = change), do: change

  def from(%{__struct__: _} = change), do: struct!(__MODULE__, Map.from_struct(change))

  def from(change) when is_map(change), do: struct!(__MODULE__, change)

  defp properties(aspect, name, %{} = from, %{} = to) do
    from
    |> Map.keys()
    |> Kernel.++(Map.keys(to))
    |> Enum.uniq()
    |> Enum.sort_by(&to_string/1)
    |> Enum.flat_map(fn option ->
      case {Map.get(from, option), Map.get(to, option)} do
        {same, same} ->
          []

        {old, new} ->
          [
            %__MODULE__{
              aspect: aspect,
              kind: :changed,
              subject: name,
              option: to_string(option),
              from: old,
              to: new
            }
          ]
      end
    end)
  end

  defp properties(aspect, name, from, to),
    do: [%__MODULE__{aspect: aspect, kind: :changed, subject: name, from: from, to: to}]
end
