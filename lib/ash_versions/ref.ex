defmodule AshVersions.Ref do
  @moduledoc """
  An exact reference to one version of one registered artifact: its registry `type`, its
  `key` (the entry's identity), its `version`, and its `content_hash` when the type keeps
  one.

  `c:AshVersions.Registry.artifacts/0` says what a type is; make a ref from a record with
  the registry's `ref/2` and find the version it names with `resolve/2`.

  Every part is a string, so a ref read back from storage equals the one written, and
  reading one never creates an atom: a type the registry does not know stays a string and
  resolves to `:unknown_type`. `version` is `nil` only for a type that keeps no version
  attribute, which its content hash then names. A ref holds no tenant: it is resolved in
  the viewer's.

  ## Two forms

  `to_string/1` and `parse/1` use `type:key@version#content_hash`, each part
  percent-encoded and the version or hash left out when there is none:

      note:intake@2#9f86d0
      snippet:intake#9f86d0

  `to_map/1` and `from_map/1` use a map of four string keys, `"type"`, `"key"`,
  `"version"` and `"content_hash"`, the absent ones `nil`. It survives JSON.

  Both readers are strict: anything the matching writer would not have written is
  `{:error, :malformed}`.
  """

  import Kernel, except: [to_string: 1]

  @enforce_keys [:type, :key]
  defstruct [:type, :key, :version, :content_hash]

  @type t :: %__MODULE__{
          type: String.t(),
          key: String.t(),
          version: String.t() | nil,
          content_hash: String.t() | nil
        }

  @doc """
  A ref from its parts. `{:error, :malformed}` when the type or key is absent, when both
  the version and the content hash are, or when a part is empty or not text.
  """
  @spec new(atom() | String.t(), String.t(), String.t() | integer() | nil, String.t() | nil) ::
          {:ok, t()} | {:error, :malformed}
  def new(type, key, version, content_hash \\ nil)

  def new(type, key, version, content_hash) when is_atom(type) and not is_nil(type),
    do: new(Atom.to_string(type), key, version, content_hash)

  def new(type, key, version, content_hash) when is_integer(version),
    do: new(type, key, Integer.to_string(version), content_hash)

  def new(type, key, version, content_hash) do
    if text?(type) and text?(key) and (is_nil(version) or text?(version)) and
         (is_nil(content_hash) or text?(content_hash)) and
         not (is_nil(version) and is_nil(content_hash)) do
      {:ok, %__MODULE__{type: type, key: key, version: version, content_hash: content_hash}}
    else
      {:error, :malformed}
    end
  end

  defp text?(value), do: is_binary(value) and value != "" and String.valid?(value)

  @doc "The string form, `type:key@version#content_hash`."
  @spec to_string(t()) :: String.t()
  def to_string(%__MODULE__{} = ref) do
    encode(ref.type) <>
      ":" <> encode(ref.key) <> part("@", ref.version) <> part("#", ref.content_hash)
  end

  defp part(_mark, nil), do: ""
  defp part(mark, value), do: mark <> encode(value)

  defp encode(value), do: URI.encode(value, &URI.char_unreserved?/1)

  @doc "Reads the string form back."
  @spec parse(term()) :: {:ok, t()} | {:error, :malformed}
  def parse(text) when is_binary(text) do
    with {:ok, rest, hash} <- split(text, "#"),
         {:ok, rest, version} <- split(rest, "@"),
         {:ok, type, key} when is_binary(key) <- split(rest, ":"),
         {:ok, ref} <- new(decode(type), decode(key), decode(version), decode(hash)),
         # One ref has one string: an encoding `to_string/1` would not write is refused.
         ^text <- to_string(ref) do
      {:ok, ref}
    else
      _malformed -> {:error, :malformed}
    end
  end

  def parse(_other), do: {:error, :malformed}

  defp split(text, mark) do
    case String.split(text, mark) do
      [text] -> {:ok, text, nil}
      [text, part] -> {:ok, text, part}
      _more -> :error
    end
  end

  # A broken escape decodes to "", which no part may be.
  defp decode(nil), do: nil

  defp decode(part) do
    URI.decode(part)
  rescue
    ArgumentError -> ""
  end

  @doc "The map form, with string keys."
  @spec to_map(t()) :: %{String.t() => String.t() | nil}
  def to_map(%__MODULE__{} = ref) do
    %{
      "type" => ref.type,
      "key" => ref.key,
      "version" => ref.version,
      "content_hash" => ref.content_hash
    }
  end

  @doc "Reads the map form back. All four keys must be there, and no other."
  @spec from_map(term()) :: {:ok, t()} | {:error, :malformed}
  def from_map(
        %{"type" => type, "key" => key, "version" => version, "content_hash" => hash} = map
      )
      when map_size(map) == 4 and is_binary(type) and not is_integer(version),
      do: new(type, key, version, hash)

  def from_map(_other), do: {:error, :malformed}
end
