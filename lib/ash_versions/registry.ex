defmodule AshVersions.Registry do
  @moduledoc """
  A version registry: every versioned thing a person authors, reviews or releases,
  declared once as an `AshVersions.Artifact`, and the reads a version page needs.

  From an entry alone a type gets:

    * **discovery**: its newest versions, read as the viewer (`discover/2`, `list/4`);
    * **a header**: identity, version, lifecycle, content hash, provenance, what it
      references and who published it (`header/4`), with the row it was opened from, so
      a draft cannot pass for the version that row used (`used_by/5`);
    * **a semantic diff** against its predecessor (`previous/4`) or any other version
      (`diff/4`);
    * **validation**: the stored version checked again (`validation/2`);
    * **exact references** (`AshVersions.Ref`): one made from a record (`ref/2`), the
      version one names (`resolve/3`), and whether what a record references is pinned
      (`dependencies/4`).

  ## What the host declares

  A host module `use`s this one and implements the callbacks:

      defmodule MyApp.Versions do
        use AshVersions.Registry

        @impl true
        def artifacts, do: [%AshVersions.Artifact{type: :process, ...}]

        @impl true
        def tenant(actor), do: actor.organization_id

        @impl true
        def open?(door, actor), do: MyApp.Doors.open?(door, actor)

        @impl true
        def publisher(entry, record, actor), do: MyApp.Audit.who_published(entry, record, actor)

        @impl true
        def translate(label), do: Gettext.dgettext(MyAppWeb.Gettext, "versions", label)
      end

  `use` defines the reads on the host module, each the function of the same name here
  with the host as the registry: `all/0`, `fetch/1`, `for_resource/1`, `discover/1`,
  `list/2,3`, `get/3`, `previous/3`, `header/3`, `published_by/3`, `used_by/4`,
  `aspects/1`, `diff/4`, `validation/2`, `lifecycle/2`, `ref/2`, `resolve/2` and
  `dependencies/3`, and the type `state/0`.

  ## Reading is always as the viewer

  Every read goes through the resource's own policies with the viewer's actor and the
  tenant `tenant/1` names, behind the entry's door (`open?/2`). A version the viewer may
  not read is `:unreadable`, which a page must never show as missing, unchanged or valid.
  Two reads are made as the system, each only when the viewer can read nothing, and each
  using only that a row exists, never what it holds: `previous/4` asks whether there is an
  earlier version at all, and `resolve/3` whether the version a ref names is there.
  """

  require Ash.Query

  import Ash.Expr, only: [expr: 1, ref: 1]

  alias Ash.Resource.Info
  alias AshVersions.{Artifact, Change, Ref, TemporalHistory}

  @recent 20

  @typedoc "What `diff/4` found. Only `{:unchanged, _}` means no changes."
  @type state ::
          {:changes, [Change.t()]}
          | {:unchanged, :same_content | :compared}
          | :uncovered
          | :no_differ
          | :first
          | :unchained
          | {:unreadable, :from}
          | {:failed, term()}

  @typedoc "Who published a version."
  @type publisher :: {:ok, String.t()} | :not_recorded | :unreadable

  @typedoc "What `resolve/3` found. Only `{:ok, record}` is the exact version."
  @type resolution ::
          {:ok, struct()}
          | {:unverified, struct()}
          | :content_mismatch
          | :ambiguous
          | :unreadable
          | :missing
          | :unknown_type

  @typedoc "One thing a record references, and whether it is pinned (`dependencies/4`)."
  @type dependency :: %{
          reference: Artifact.referenced(),
          status: :pinned | :unpinned | :unreadable | :missing,
          reason: :name_only | :unverified | :content_mismatch | :ambiguous | :unknown_type | nil
        }

  @doc "Every entry, in the order pages list them. Types are unique."
  @callback artifacts() :: [Artifact.t()]

  @doc "The tenant every read is made in, for `actor`."
  @callback tenant(actor :: term()) :: term()

  @doc "Whether `actor` may see the types behind `door` at all."
  @callback open?(door :: term(), actor :: term()) :: boolean()

  @doc """
  Who published `record`, from the host's record of the entry's `published` actions:
  `{:ok, name}`, `:not_recorded` when nothing records it, or `:unreadable` when the viewer
  may not read that record (which is not "none recorded"). Called only for an entry whose
  `published` is not empty.
  """
  @callback publisher(Artifact.t(), record :: struct(), actor :: term()) :: publisher()

  @doc "An entry's `label` in the viewer's words."
  @callback translate(label :: String.t()) :: String.t()

  defmacro __using__(_opts) do
    quote do
      @behaviour AshVersions.Registry

      @type state :: AshVersions.Registry.state()

      @doc "Every entry, in registry order."
      def all, do: AshVersions.Registry.all(__MODULE__)

      @doc "The entry for `type` (an atom or its name), or `nil`."
      def fetch(type), do: AshVersions.Registry.fetch(__MODULE__, type)

      @doc "The entry whose versions are rows of `resource`, or `nil`."
      def for_resource(resource), do: AshVersions.Registry.for_resource(__MODULE__, resource)

      @doc "Every type the viewer's doors admit, each with its newest versions (`AshVersions.Registry.discover/2`)."
      def discover(actor), do: AshVersions.Registry.discover(__MODULE__, actor)

      @doc "The newest versions of `entry` the viewer may read (`AshVersions.Registry.list/4`)."
      def list(entry, actor, limit \\ 20),
        do: AshVersions.Registry.list(__MODULE__, entry, actor, limit)

      @doc "One version by id, read as the viewer, or `:unreadable` (`AshVersions.Registry.get/4`)."
      def get(entry, id, actor), do: AshVersions.Registry.get(__MODULE__, entry, id, actor)

      @doc "The version `record` follows (`AshVersions.Registry.previous/4`)."
      def previous(entry, record, actor),
        do: AshVersions.Registry.previous(__MODULE__, entry, record, actor)

      @doc "What a header shows of `record` (`AshVersions.Registry.header/4`)."
      def header(entry, record, actor),
        do: AshVersions.Registry.header(__MODULE__, entry, record, actor)

      @doc "Who published `record` (`AshVersions.Registry.published_by/4`)."
      def published_by(entry, record, actor),
        do: AshVersions.Registry.published_by(__MODULE__, entry, record, actor)

      @doc "Whether the row `run_id` used `record` (`AshVersions.Registry.used_by/5`)."
      def used_by(entry, record, run_id, actor),
        do: AshVersions.Registry.used_by(__MODULE__, entry, record, run_id, actor)

      @doc "What `entry`'s differ compares (`AshVersions.Registry.aspects/1`)."
      defdelegate aspects(entry), to: AshVersions.Registry

      @doc "What changed between two versions (`AshVersions.Registry.diff/4`)."
      defdelegate diff(entry, from, to, opts), to: AshVersions.Registry

      @doc "`record` checked again (`AshVersions.Registry.validation/2`)."
      defdelegate validation(entry, record), to: AshVersions.Registry

      @doc "`record`'s lifecycle state and class (`AshVersions.Registry.lifecycle/2`)."
      defdelegate lifecycle(entry, record), to: AshVersions.Registry

      @doc "The exact reference to `record` (`AshVersions.Registry.ref/2`)."
      defdelegate ref(entry, record), to: AshVersions.Registry

      @doc "The version `ref` names, read as the viewer (`AshVersions.Registry.resolve/3`)."
      def resolve(ref, actor), do: AshVersions.Registry.resolve(__MODULE__, ref, actor)

      @doc "What `record` references, and whether each is pinned (`AshVersions.Registry.dependencies/4`)."
      def dependencies(entry, record, actor),
        do: AshVersions.Registry.dependencies(__MODULE__, entry, record, actor)
    end
  end

  # --- the registry -----------------------------------------------------------------

  @doc "Every entry of `registry`, in registry order."
  @spec all(module()) :: [Artifact.t()]
  def all(registry), do: registry.artifacts()

  @doc "The entry for `type` (an atom or its name), or `nil`."
  @spec fetch(module(), atom() | String.t() | nil) :: Artifact.t() | nil
  def fetch(_registry, nil), do: nil
  def fetch(registry, type) when is_atom(type), do: Enum.find(all(registry), &(&1.type == type))

  def fetch(registry, name) when is_binary(name),
    do: Enum.find(all(registry), &(Atom.to_string(&1.type) == name))

  @doc "The entry whose versions are rows of `resource`, or `nil`."
  @spec for_resource(module(), module()) :: Artifact.t() | nil
  def for_resource(registry, resource), do: Enum.find(all(registry), &(&1.resource == resource))

  @doc "What `entry`'s differ compares, as `[{aspect, label}]`; `[]` with no differ."
  @spec aspects(Artifact.t()) :: [{atom(), String.t()}]
  def aspects(%Artifact{differ: nil}), do: []
  def aspects(%Artifact{differ: differ}), do: differ.aspects()

  # --- reading, as the viewer -------------------------------------------------------

  @doc """
  Every type the viewer's doors admit, each with its newest versions the viewer may read:
  `[%{artifact:, items: {:ok, [record]} | {:error, reason}}]`. A type behind a closed
  door is left out, rather than listed empty.
  """
  @spec discover(module(), term()) :: [
          %{artifact: Artifact.t(), items: {:ok, [struct()]} | {:error, term()}}
        ]
  def discover(registry, actor) do
    for entry <- all(registry), registry.open?(entry.door, actor) do
      %{artifact: entry, items: list(registry, entry, actor)}
    end
  end

  @doc """
  The newest versions of `entry` the viewer may read, or `{:error, reason}`. Newest is by
  the lineage's order when it is `:inserted_at`, otherwise by `created_on` when the
  resource has it and `inserted_at` when it does not.
  """
  @spec list(module(), Artifact.t(), term(), pos_integer()) ::
          {:ok, [struct()]} | {:error, term()}
  def list(registry, entry, actor, limit \\ @recent) do
    registry
    |> query(entry, actor)
    |> Ash.Query.sort([{at(entry), :desc}])
    |> Ash.Query.limit(limit)
    |> Ash.read()
  end

  @doc "One version of `entry` by id, read as the viewer behind its door, or `:unreadable`."
  @spec get(module(), Artifact.t(), String.t(), term()) :: {:ok, struct()} | :unreadable
  def get(registry, entry, id, actor) do
    with true <- registry.open?(entry.door, actor),
         {:ok, id} when is_binary(id) <- Ash.Type.cast_input(Ash.Type.UUID, id, []),
         {:ok, %{} = record} <-
           registry |> query(entry, actor) |> Ash.Query.filter(id == ^id) |> Ash.read_one() do
      {:ok, record}
    else
      _unreadable -> :unreadable
    end
  end

  @doc """
  The version `record` follows: `{:ok, predecessor}`, `:first` when it has none,
  `:unchained` when the type keeps no versions, or `{:unreadable, :from}` when the
  predecessor could not be read.

  When the viewer can read no predecessor, a version numbered `1` is first and one
  numbered after `1` has a predecessor the viewer cannot see, never "first". A version
  labelled freely says nothing by its label, so whether an earlier row exists at all is
  asked as the system, in the viewer's tenant and scope: only that it exists is used.
  """
  @spec previous(module(), Artifact.t(), struct(), term()) ::
          {:ok, struct()} | :first | :unchained | {:unreadable, :from}
  def previous(_registry, %Artifact{lineage: nil}, _record, _actor), do: :unchained

  def previous(registry, %Artifact{} = entry, record, actor) do
    registry
    |> query(entry, actor)
    |> earlier_than(entry, record)
    |> Ash.Query.sort([{Keyword.fetch!(entry.lineage, :order), :desc}])
    |> Ash.Query.limit(1)
    |> Ash.read()
    |> case do
      {:ok, [predecessor]} -> {:ok, predecessor}
      {:ok, []} -> first_or_hidden(registry, entry, record, actor)
      {:error, _error} -> {:unreadable, :from}
    end
  end

  defp first_or_hidden(registry, %Artifact{version: version} = entry, record, actor)
       when not is_nil(version) do
    case Map.get(record, version) do
      label when label in [1, "1"] ->
        :first

      number when is_integer(number) ->
        {:unreadable, :from}

      _label ->
        if earlier?(registry, entry, record, actor), do: {:unreadable, :from}, else: :first
    end
  end

  defp first_or_hidden(_registry, _entry, _record, _actor), do: :first

  defp earlier?(registry, entry, record, actor) do
    registry
    |> system_query(entry, actor)
    |> earlier_than(entry, record)
    |> Ash.exists?(authorize?: false)
  end

  defp earlier_than(query, %Artifact{lineage: lineage}, record) do
    key = Keyword.fetch!(lineage, :key)
    order = Keyword.fetch!(lineage, :order)
    key_value = Map.fetch!(record, key)
    order_value = Map.fetch!(record, order)

    Ash.Query.do_filter(
      query,
      expr(^ref(key) == ^key_value and ^ref(order) < ^order_value and id != ^record.id)
    )
  end

  @doc """
  What changed between two versions of `entry`. `from` is a record, or the result of
  `previous/4` or `get/4`:

    * `{:changes, changes}`: what the differ found;
    * `{:unchanged, :same_content}`: the differ found nothing and the content hashes
      match; `{:unchanged, :compared}`: it found nothing and there is no hash to check;
    * `:uncovered`: the differ found nothing it covers, but the content hashes differ;
    * `:no_differ`: the type has no semantic diff;
    * `:first`, `:unchained` and `{:unreadable, :from}`: nothing to compare against;
    * `{:failed, reason}`: the differ could not compare, raised, or was handed versions
      of another type.

  Only `{:unchanged, _}` means "no changes".
  """
  @spec diff(Artifact.t(), term(), struct() | :unreadable, keyword()) :: state()
  def diff(entry, from, to, opts)
  def diff(_entry, _from, :unreadable, _opts), do: {:failed, :unreadable}
  def diff(%Artifact{differ: nil}, _from, _to, _opts), do: :no_differ
  def diff(entry, {:ok, from}, to, opts), do: diff(entry, from, to, opts)
  def diff(_entry, :unreadable, _to, _opts), do: {:unreadable, :from}
  def diff(_entry, {:unreadable, :from} = state, _to, _opts), do: state
  def diff(_entry, state, _to, _opts) when state in [:first, :unchained], do: state

  def diff(
        %Artifact{differ: differ, resource: resource} = entry,
        %{__struct__: resource} = from,
        %{__struct__: resource} = to,
        opts
      ) do
    case differ.diff(from, to, opts) do
      {:ok, [_ | _] = changes} -> {:changes, changes}
      {:ok, []} -> unchanged(entry, from, to)
      {:error, reason} -> {:failed, reason}
      other -> {:failed, {:unexpected, other}}
    end
  rescue
    error -> {:failed, Exception.message(error)}
  end

  def diff(_entry, other, _to, _opts), do: {:failed, {:unexpected, other}}

  defp unchanged(%Artifact{content_hash: nil}, _from, _to), do: {:unchanged, :compared}

  defp unchanged(%Artifact{content_hash: hash}, from, to) do
    case {Map.get(from, hash), Map.get(to, hash)} do
      {same, same} when is_binary(same) -> {:unchanged, :same_content}
      {old, new} when is_binary(old) and is_binary(new) -> :uncovered
      _no_hash -> {:unchanged, :compared}
    end
  end

  @doc """
  `record` checked again: `{:ok, []}` (checked, nothing wrong), `{:ok, problems}`,
  `:undeclared` (the type declares no check) or `{:failed, reason}` (it could not be
  checked, raised or answered something else). Only `{:ok, []}` is valid.
  """
  @spec validation(Artifact.t(), struct()) ::
          {:ok, [String.t()]} | :undeclared | {:failed, term()}
  def validation(%Artifact{validate: nil}, _record), do: :undeclared

  def validation(%Artifact{validate: validate}, record) do
    case validate.(record) do
      {:ok, problems} when is_list(problems) -> {:ok, Enum.map(problems, &to_string/1)}
      {:error, reason} -> {:failed, reason}
      other -> {:failed, {:unexpected, other}}
    end
  rescue
    error -> {:failed, Exception.message(error)}
  end

  @doc """
  `record`'s lifecycle: `{state, class}`, the class `:draft`, `:current`, `:past` or
  `:unknown` for a state the entry does not name; `nil` when the type has none.
  """
  @spec lifecycle(Artifact.t(), struct()) :: {atom(), Artifact.class()} | nil
  def lifecycle(%Artifact{lifecycle: nil}, _record), do: nil

  def lifecycle(%Artifact{lifecycle: {attribute, classes}}, record) do
    state = Map.get(record, attribute)
    {state, Map.get(classes, state, :unknown)}
  end

  @doc """
  What a header shows of `record`: `%{type, label, identity, version, lifecycle,
  content_hash, parent, references, published_by}`, the label in the viewer's words
  (`translate/1`). `references` is always `[{kind, name}]`: an exact ref is shown by its
  type and key, and `dependencies/4` gives the version it pins.
  """
  @spec header(module(), Artifact.t(), struct(), term()) :: map()
  def header(registry, entry, record, actor) do
    %{
      type: entry.type,
      label: registry.translate(entry.label),
      identity: Map.get(record, entry.identity),
      version: entry.version && Map.get(record, entry.version),
      lifecycle: lifecycle(entry, record),
      content_hash: entry.content_hash && Map.get(record, entry.content_hash),
      parent: entry.parent && Map.get(record, entry.parent),
      references: if(entry.references, do: named(registry, entry.references.(record)), else: []),
      published_by: published_by(registry, entry, record, actor)
    }
  end

  # A page matches `{kind, name}`, so an exact ref takes that shape in a header.
  defp named(registry, references) do
    Enum.map(references, fn
      %Ref{type: type, key: key} ->
        entry = fetch(registry, type)
        {if(entry, do: entry.type, else: type), key}

      reference ->
        reference
    end)
  end

  @doc """
  Who published `record`: `:not_recorded` for a type with no `published` actions,
  otherwise what the registry's `publisher/3` says.
  """
  @spec published_by(module(), Artifact.t(), struct(), term()) :: publisher()
  def published_by(_registry, %Artifact{published: []}, _record, _actor), do: :not_recorded
  def published_by(registry, entry, record, actor), do: registry.publisher(entry, record, actor)

  @doc """
  Whether the row `run_id` (of the entry's `runs` resource) used `record`: `{:this, run}`
  when it pinned this version, `{:other, run}` when it pinned another, `:unreadable` when
  the row cannot be read, and `nil` when there is no row or the type has no `runs`.
  """
  @spec used_by(module(), Artifact.t(), struct(), String.t() | nil, term()) ::
          {:this | :other, struct()} | :unreadable | nil
  def used_by(_registry, _entry, _record, nil, _actor), do: nil
  def used_by(_registry, %Artifact{runs: nil}, _record, _run_id, _actor), do: nil

  def used_by(registry, %Artifact{runs: {resource, attribute}}, record, run_id, actor) do
    with {:ok, id} when is_binary(id) <- Ash.Type.cast_input(Ash.Type.UUID, run_id, []),
         {:ok, %{} = run} <-
           resource
           |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: registry.tenant(actor))
           |> Ash.Query.filter(id == ^id)
           |> Ash.read_one() do
      if Map.get(run, attribute) == record.id, do: {:this, run}, else: {:other, run}
    else
      _unreadable -> :unreadable
    end
  end

  # --- exact references ---------------------------------------------------------------

  @doc """
  The exact reference to `record`, a version of `entry`. Its version is:

    * for a temporal resource, the instant the version starts, whatever `version` names;
    * otherwise the entry's `version` attribute;
    * `nil` for a type with neither, which its content hash then names.

  `{:error, reason}` when no exact ref can be made: `:wrong_resource`, `:no_key`,
  `:no_version` (none on the record, or a type with neither a version nor a content hash)
  or `:no_content_hash` (the type keeps one and the record has none, as a draft may not).
  """
  @spec ref(Artifact.t(), struct()) ::
          {:ok, Ref.t()}
          | {:error, :wrong_resource | :no_key | :no_version | :no_content_hash}
  def ref(%Artifact{resource: resource} = entry, %{__struct__: resource} = record) do
    with {:ok, key} <- present(text(Map.get(record, entry.identity)), :no_key),
         {:ok, version} <- version_part(entry, record),
         {:ok, hash} <- hash_part(entry, record) do
      Ref.new(entry.type, key, version, hash)
    end
  end

  def ref(%Artifact{}, _other), do: {:error, :wrong_resource}

  defp present(nil, reason), do: {:error, reason}
  defp present(value, _reason), do: {:ok, value}

  defp version_part(%Artifact{resource: resource} = entry, record) do
    cond do
      temporal?(resource) ->
        present(record |> TemporalHistory.starts_at() |> instant_text(), :no_version)

      entry.version ->
        present(text(Map.get(record, entry.version)), :no_version)

      # The content hash names it.
      entry.content_hash ->
        {:ok, nil}

      true ->
        {:error, :no_version}
    end
  end

  defp hash_part(%Artifact{content_hash: nil}, _record), do: {:ok, nil}

  defp hash_part(%Artifact{content_hash: attribute}, record),
    do: present(text(Map.get(record, attribute)), :no_content_hash)

  defp temporal?(resource), do: not is_nil(Info.temporal_attribute(resource))

  defp instant_text(%DateTime{} = instant),
    do: instant |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_iso8601()

  defp instant_text(_unbounded), do: nil

  # An attribute's value as a ref holds it; `nil` for one that is blank or was withheld.
  defp text(value) when value in [nil, ""] or is_list(value), do: nil
  defp text(value), do: if(String.Chars.impl_for(value), do: to_string(value))

  @doc """
  The version `ref` names, read as the viewer behind its type's door:

    * `{:ok, record}`: the exact version, its content hash matching when the type keeps one;
    * `{:unverified, record}`: a version answers to the ref, but the ref does not pin what
      `ref/2` would: it leaves out the version or the content hash the type keeps, or gives
      one the type does not;
    * `:content_mismatch`: the version is there and its content hash is not the ref's;
    * `:ambiguous`: more than one readable row answers to it, such as a tenant's own row
      and one that holds for every tenant;
    * `:unreadable`: the viewer may not read it, its door is closed, or the read failed;
    * `:missing`: no such version exists in the viewer's tenant and scope;
    * `:unknown_type`: the registry has no such type.

  Only `{:ok, record}` is the version that was pinned. When the viewer can read no such
  version, whether one exists is asked as the system, in the viewer's tenant and scope, so
  a hidden version is never called missing. Behind a closed door nothing is asked.

  The hash compared is the one the row was stamped with. It is not computed again: that is
  the entry's `validate` (`AshVersions.ContentHash.problems/3`).
  """
  @spec resolve(module(), Ref.t(), term()) :: resolution()
  def resolve(registry, %Ref{} = ref, actor) do
    case fetch(registry, ref.type) do
      nil ->
        :unknown_type

      entry ->
        if registry.open?(entry.door, actor),
          do: locate(registry, entry, ref, actor),
          else: :unreadable
    end
  end

  defp locate(registry, entry, ref, actor) do
    with {:ok, named, as_of} <- criteria(entry, ref) do
      exact = named ++ hash_filter(entry, ref)

      case registry |> query(entry, actor, as_of) |> rows(exact, as_of) do
        {:ok, []} -> not_found(registry, entry, {named, exact, as_of}, actor)
        {:ok, [record]} -> verified(entry, ref, record)
        {:ok, _several} -> :ambiguous
        {:error, _error} -> :unreadable
      end
    end
  end

  defp verified(entry, ref, record) do
    if ref(entry, record) == {:ok, ref}, do: {:ok, record}, else: {:unverified, record}
  end

  defp not_found(registry, entry, {named, exact, as_of}, actor) do
    viewer = query(registry, entry, actor, as_of)
    system = system_query(registry, entry, actor, as_of)

    cond do
      rows(system, exact, as_of) != {:ok, []} -> :unreadable
      match?({:ok, [_ | _]}, rows(viewer, named, as_of)) -> :content_mismatch
      rows(system, named, as_of) != {:ok, []} -> :unreadable
      true -> :missing
    end
  end

  # What finds the rows a ref names: attribute filters and, for a temporal type, the
  # instant to read at. `:missing` when no row could hold the ref's key or version.
  defp criteria(%Artifact{resource: resource} = entry, ref) do
    with {:ok, key} <- cast(resource, entry.identity, ref.key),
         {:ok, version, as_of} <- version_filter(entry, ref.version) do
      {:ok, [{entry.identity, key}] ++ version, as_of}
    end
  end

  defp version_filter(_entry, nil), do: {:ok, [], nil}

  defp version_filter(%Artifact{resource: resource, version: attribute}, text) do
    cond do
      temporal?(resource) ->
        case DateTime.from_iso8601(text) do
          {:ok, instant, _offset} -> {:ok, [], instant}
          {:error, _reason} -> :missing
        end

      attribute ->
        with {:ok, version} <- cast(resource, attribute, text),
             do: {:ok, [{attribute, version}], nil}

      true ->
        {:ok, [], nil}
    end
  end

  defp hash_filter(%Artifact{content_hash: attribute}, %Ref{content_hash: hash})
       when not is_nil(attribute) and not is_nil(hash),
       do: [{attribute, hash}]

  defp hash_filter(_entry, _ref), do: []

  # A ref's text as the attribute holds it. Text that casts to a value written another way
  # ("01" for 1) names no version.
  defp cast(resource, name, text) do
    %{type: type, constraints: constraints} = Info.attribute(resource, name)

    with {:ok, value} when not is_nil(value) <- Ash.Type.cast_input(type, text, constraints),
         ^text <- text(value) do
      {:ok, value}
    else
      _other -> :missing
    end
  end

  # Two rows are enough to know a ref is ambiguous.
  defp rows(query, filters, nil),
    do: query |> Ash.Query.do_filter(filters) |> Ash.Query.limit(2) |> Ash.read()

  # A temporal read finds the version valid at the instant; the ref names the one that
  # starts there.
  defp rows(query, filters, as_of) do
    with {:ok, records} <- query |> Ash.Query.do_filter(filters) |> Ash.read() do
      {:ok, Enum.filter(records, &starts_at?(&1, as_of))}
    end
  end

  defp starts_at?(record, instant) do
    case TemporalHistory.starts_at(record) do
      %DateTime{} = start -> DateTime.compare(start, instant) == :eq
      _unbounded -> false
    end
  end

  @doc """
  What `record` references directly, and whether each is pinned: `{:ok, dependencies}` in
  the order `references` gave them, each `%{reference:, status:, reason:}`:

  | `status` | `reason` | |
  |---|---|---|
  | `:pinned` | `nil` | an exact ref, and the viewer read the version it names |
  | `:unpinned` | `:name_only` | `{kind, name}` for a registry type: no version is named |
  | `:unpinned` | `:unknown_type` | its kind is not a registry type, so nothing here can pin it |
  | `:unpinned` | `:unverified`, `:content_mismatch`, `:ambiguous` | as `resolve/3` found |
  | `:unreadable` | `nil` | the viewer may not read it |
  | `:missing` | `nil` | no such version exists |

  `:undeclared` when the type does not say what it references, which is not "nothing", and
  `{:failed, reason}` when `references` raised or answered something else. A caller that
  requires pinned dependencies accepts only `{:ok, dependencies}` with every status
  `:pinned`. The dependencies' own dependencies are not followed.
  """
  @spec dependencies(module(), Artifact.t(), struct(), term()) ::
          {:ok, [dependency()]} | :undeclared | {:failed, term()}
  def dependencies(_registry, %Artifact{references: nil}, _record, _actor), do: :undeclared

  def dependencies(registry, %Artifact{references: references}, record, actor) do
    with {:ok, references} <- referenced(references, record) do
      {:ok, Enum.map(references, &dependency(registry, &1, actor))}
    end
  end

  defp referenced(references, record) do
    case references.(record) do
      list when is_list(list) ->
        case Enum.reject(list, &reference?/1) do
          [] -> {:ok, list}
          [other | _rest] -> {:failed, {:unexpected, other}}
        end

      other ->
        {:failed, {:unexpected, other}}
    end
  rescue
    error -> {:failed, Exception.message(error)}
  end

  defp reference?(%Ref{}), do: true
  defp reference?({kind, _name}), do: is_atom(kind) or is_binary(kind)
  defp reference?(_other), do: false

  defp dependency(registry, %Ref{} = ref, actor) do
    {status, reason} =
      case resolve(registry, ref, actor) do
        {:ok, _record} -> {:pinned, nil}
        {:unverified, _record} -> {:unpinned, :unverified}
        status when status in [:unreadable, :missing] -> {status, nil}
        reason -> {:unpinned, reason}
      end

    %{reference: ref, status: status, reason: reason}
  end

  defp dependency(registry, {kind, _name} = reference, _actor) do
    reason = if fetch(registry, kind), do: :name_only, else: :unknown_type
    %{reference: reference, status: :unpinned, reason: reason}
  end

  defp query(registry, entry, actor, as_of \\ nil),
    do: scoped_query(registry, entry, actor, [actor: actor], as_of)

  defp system_query(registry, entry, actor, as_of \\ nil),
    do: scoped_query(registry, entry, actor, [authorize?: false], as_of)

  defp scoped_query(registry, %Artifact{resource: resource, scope: scope}, actor, opts, as_of) do
    tenant = registry.tenant(actor)

    resource
    |> Ash.Query.for_read(:read, %{}, [tenant: tenant] ++ as_of(as_of) ++ opts)
    |> scoped(scope, tenant)
  end

  defp as_of(nil), do: []
  defp as_of(instant), do: [as_of: instant]

  # Rows carrying the tenant in an attribute rather than the data layer's tenancy: the
  # tenant's own rows and the ones that hold for every tenant.
  defp scoped(query, {:attribute, attribute}, tenant),
    do: Ash.Query.do_filter(query, expr(is_nil(^ref(attribute)) or ^ref(attribute) == ^tenant))

  defp scoped(query, :tenant, _tenant), do: query

  defp at(%Artifact{lineage: [key: _, order: :inserted_at]}), do: :inserted_at

  defp at(%Artifact{resource: resource}) do
    if Info.attribute(resource, :created_on), do: :created_on, else: :inserted_at
  end
end
