defmodule AshVersions.Test.PinnedVersions do
  @moduledoc false
  # A host registry whose types cover what an exact reference depends on: numbered and
  # hashed, labelled in a column scope, temporal, and types with no version attribute.
  use AshVersions.Registry

  alias AshVersions.Artifact
  alias AshVersions.Test.{Note, Revision, Status}

  @impl true
  def artifacts do
    [
      %Artifact{
        type: :note,
        label: "Note",
        resource: Note,
        identity: :key,
        version: :version,
        scope: :tenant,
        content_hash: :content_hash,
        # What a test put in the body is what the note says it references.
        references: fn
          %{body: %{"raise" => message}} -> raise message
          %{body: body} -> Map.get(body, "references", [])
        end,
        door: :signed_in
      },
      %Artifact{
        type: :revision,
        label: "Revision",
        resource: Revision,
        identity: :name,
        version: :revision,
        scope: {:attribute, :org},
        door: :signed_in
      },
      %Artifact{
        type: :stamped,
        label: "Stamped revision",
        resource: Revision,
        identity: :name,
        version: :revision,
        scope: {:attribute, :org},
        content_hash: :content_hash,
        door: :auditor
      },
      %Artifact{
        type: :status,
        label: "Status",
        resource: Status,
        identity: :id,
        scope: :tenant,
        door: :signed_in
      },
      %Artifact{
        type: :snippet,
        label: "Snippet",
        resource: Note,
        identity: :key,
        scope: :tenant,
        content_hash: :content_hash,
        door: :signed_in
      },
      %Artifact{
        type: :label,
        label: "Label",
        resource: Note,
        identity: :key,
        scope: :tenant,
        door: :signed_in
      }
    ]
  end

  @impl true
  def tenant(actor), do: actor.org

  @impl true
  def open?(door, actor), do: door in actor.doors

  @impl true
  def publisher(_entry, _record, _actor), do: :not_recorded

  @impl true
  def translate(label), do: label
end
