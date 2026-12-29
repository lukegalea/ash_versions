defmodule AshVersions.RefTest do
  @moduledoc """
  Exact references (`AshVersions.Ref`): the value and its two forms, making one from a
  record, resolving one as the viewer, and a record's direct dependencies. Nothing that
  could not be read, found or matched is ever reported as pinned.
  """

  use ExUnit.Case, async: true

  alias AshVersions.Ref
  alias AshVersions.Test.{Note, PinnedVersions, Revision, Status}

  @all_doors [:signed_in, :auditor]

  defp viewer(org, attrs \\ %{}),
    do: Map.merge(%{id: Ash.UUID.generate(), org: org, doors: @all_doors}, attrs)

  defp org, do: "org-#{System.unique_integer([:positive])}"

  defp note!(org, version, attrs \\ %{}) do
    Ash.Seed.seed!(
      Note,
      Map.merge(%{org: org, key: "intake", version: version, content_hash: "h#{version}"}, attrs),
      tenant: org
    )
  end

  defp revision!(org, name, revision, attrs \\ %{}),
    do: Ash.Seed.seed!(Revision, Map.merge(%{org: org, name: name, revision: revision}, attrs))

  defp ref!(type, record) do
    {:ok, ref} = PinnedVersions.ref(PinnedVersions.fetch(type), record)
    ref
  end

  defp new!(type, key, version, hash \\ nil) do
    {:ok, ref} = Ref.new(type, key, version, hash)
    ref
  end

  describe "the value" do
    test "holds strings, so a parsed ref equals the one it was written from" do
      assert {:ok, %Ref{type: "note", key: "intake", version: "2", content_hash: "h2"}} =
               Ref.new(:note, "intake", 2, "h2")
    end

    test "round-trips through its string and map forms, whatever the parts hold" do
      for ref <- [
            new!(:note, "intake", 2, "h2"),
            new!(:note, "intake", 2),
            new!(:snippet, "intake", nil, "sha256:ab"),
            new!("note", "a:b@c#d%e/f é+ g", "1.0@rc#1", "x@y")
          ] do
        assert {:ok, ^ref} = ref |> Ref.to_string() |> Ref.parse()
        assert {:ok, ^ref} = ref |> Ref.to_map() |> Ref.from_map()

        assert {:ok, ^ref} =
                 ref |> Ref.to_map() |> Jason.encode!() |> Jason.decode!() |> Ref.from_map()
      end
    end

    test "has a fixed string and map form" do
      assert Ref.to_string(new!(:note, "in take", 2, "h2")) == "note:in%20take@2#h2"
      assert Ref.to_string(new!(:note, "intake", 2)) == "note:intake@2"
      assert Ref.to_string(new!(:snippet, "intake", nil, "h2")) == "snippet:intake#h2"

      assert Ref.to_map(new!(:note, "intake", 2)) ==
               %{"type" => "note", "key" => "intake", "version" => "2", "content_hash" => nil}
    end

    test "refuses parts that name no exact version" do
      for {type, key, version, hash} <- [
            {nil, "k", 1, nil},
            {"", "k", 1, nil},
            {:note, nil, 1, nil},
            {:note, "", 1, nil},
            {:note, "k", nil, nil},
            {:note, "k", "", "h"},
            {:note, "k", 1, ""},
            {:note, "k", 1.5, nil},
            {:note, <<255>>, 1, nil},
            {:note, "k", 1, :h}
          ] do
        assert Ref.new(type, key, version, hash) == {:error, :malformed}
      end
    end

    test "refuses malformed strings" do
      for text <- [
            nil,
            7,
            "",
            "note",
            "note:intake",
            ":intake@2",
            "note:@2",
            "note:intake@",
            "note:intake@2#",
            "note:intake@2@3",
            "note:intake@2#a#b",
            "note:intake#h@2",
            "note:a:b@2",
            "note:in take@2",
            "note:intake@2\n",
            "note:%zz@2",
            "note:%2@2",
            "note:%ff@2",
            "note:%69ntake@2",
            "note:a%2fb@2"
          ] do
        assert Ref.parse(text) == {:error, :malformed}, "accepted #{inspect(text)}"
      end
    end

    test "refuses malformed maps" do
      good = Ref.to_map(new!(:note, "intake", 2, "h2"))

      for map <- [
            nil,
            [],
            %{},
            Map.delete(good, "version"),
            Map.put(good, "extra", "x"),
            %{good | "version" => 2},
            %{good | "key" => nil},
            %{good | "version" => nil, "content_hash" => nil},
            %{type: "note", key: "intake", version: "2", content_hash: "h2"}
          ] do
        assert Ref.from_map(map) == {:error, :malformed}, "accepted #{inspect(map)}"
      end
    end

    test "creates no atom from input" do
      name = "never_an_atom_#{System.unique_integer([:positive])}"
      assert {:ok, ref} = Ref.parse("#{name}:k@1")
      assert PinnedVersions.resolve(ref, viewer(org())) == :unknown_type
      assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
    end
  end

  describe "ref/2" do
    test "names the type, key, version and content hash" do
      assert Ref.to_string(ref!(:note, note!(org(), 2))) == "note:intake@2#h2"

      assert Ref.to_string(ref!(:revision, revision!(org(), "sox", "2026.1"))) ==
               "revision:sox@2026.1"
    end

    test "names a version of a type with no version attribute by its content" do
      assert Ref.to_string(ref!(:snippet, note!(org(), 1))) == "snippet:intake#h1"
    end

    test "names a temporal version by the instant it starts" do
      status = Ash.create!(Status, %{id: 1, name: "a"}, as_of: ~U[2026-01-01 00:00:00Z])

      assert %Ref{type: "status", key: "1", version: "2026-01-01T00:00:00.000000Z"} =
               ref!(:status, status)
    end

    test "refuses a record no exact ref can be made from" do
      note = note!(org(), 1)
      ref = &PinnedVersions.ref(PinnedVersions.fetch(&1), &2)

      assert ref.(:label, note) == {:error, :no_version}
      assert ref.(:note, %{note | version: nil}) == {:error, :no_version}
      assert ref.(:note, %{note | key: nil}) == {:error, :no_key}
      assert ref.(:note, %{note | content_hash: nil}) == {:error, :no_content_hash}

      assert ref.(:note, %{note | content_hash: %Ash.ForbiddenField{}}) ==
               {:error, :no_content_hash}

      assert ref.(:revision, note) == {:error, :wrong_resource}
      assert ref.(:note, nil) == {:error, :wrong_resource}
    end
  end

  describe "resolve/2" do
    test "finds the exact version, not a neighbour" do
      org = org()
      [_v1, v2, _v3] = for version <- 1..3, do: note!(org, version)
      id = v2.id
      assert {:ok, %{id: ^id}} = PinnedVersions.resolve(ref!(:note, v2), viewer(org))
    end

    test "says missing only when no such version exists" do
      org = org()
      note!(org, 1)

      for ref <- [
            new!(:note, "intake", 9, "h9"),
            new!(:note, "other", 1, "h1"),
            new!(:note, "intake", "one", "h1"),
            new!(:note, "intake", "01", "h1"),
            new!(:snippet, "other", nil, "h1"),
            new!(:status, "1", "2026-01-01T00:00:00Z"),
            new!(:status, "1", "yesterday")
          ] do
        assert PinnedVersions.resolve(ref, viewer(org)) == :missing, Ref.to_string(ref)
      end
    end

    test "is unreadable, never missing, for a version the viewer may not read" do
      org = org()
      hidden = revision!(org, "sox", "1", %{status: :retired, content_hash: "h1"})

      assert PinnedVersions.resolve(ref!(:revision, hidden), viewer(org)) == :unreadable
      assert PinnedVersions.resolve(ref!(:stamped, hidden), viewer(org)) == :unreadable

      # Its content is not the viewer's to know either.
      assert PinnedVersions.resolve(new!(:stamped, "sox", "1", "other"), viewer(org)) ==
               :unreadable

      assert {:ok, _} =
               PinnedVersions.resolve(
                 ref!(:revision, hidden),
                 viewer(org, %{sees_retired?: true})
               )
    end

    test "is unreadable behind a closed door, whether or not the version exists" do
      org = org()
      row = revision!(org, "sox", "1", %{content_hash: "h1"})
      closed = viewer(org, %{doors: [:signed_in]})

      assert PinnedVersions.resolve(ref!(:stamped, row), closed) == :unreadable
      assert PinnedVersions.resolve(new!(:stamped, "none", "1", "h"), closed) == :unreadable
    end

    test "is unreadable when the read fails, rather than missing" do
      assert PinnedVersions.resolve(new!(:note, "intake", 1, "h1"), viewer(nil)) == :unreadable
    end

    test "reports a content hash that no longer matches as its own result" do
      org = org()
      note!(org, 1, %{content_hash: "edited"})
      note!(org, 2, %{content_hash: nil})

      assert PinnedVersions.resolve(new!(:note, "intake", 1, "h1"), viewer(org)) ==
               :content_mismatch

      assert PinnedVersions.resolve(new!(:note, "intake", 2, "h2"), viewer(org)) ==
               :content_mismatch

      assert PinnedVersions.resolve(new!(:snippet, "intake", nil, "h1"), viewer(org)) ==
               :content_mismatch
    end

    test "is unverified when the ref does not pin what the type keeps" do
      org = org()
      %{id: id} = note!(org, 1)

      assert {:unverified, %{id: ^id}} =
               PinnedVersions.resolve(new!(:note, "intake", 1), viewer(org))

      assert {:unverified, %{id: ^id}} =
               PinnedVersions.resolve(new!(:note, "intake", nil, "h1"), viewer(org))

      assert {:unverified, %{id: ^id}} =
               PinnedVersions.resolve(new!(:label, "intake", 1), viewer(org))

      revision!(org, "sox", "1")

      assert {:unverified, _} =
               PinnedVersions.resolve(new!(:revision, "sox", "1", "h1"), viewer(org))
    end

    test "resolves in the viewer's own tenant" do
      [mine, theirs] = [org(), org()]
      ref = ref!(:note, note!(theirs, 1))
      own = ref!(:revision, revision!(theirs, "sox", "1"))

      assert PinnedVersions.resolve(ref, viewer(mine)) == :missing
      assert PinnedVersions.resolve(own, viewer(mine)) == :missing
      assert {:ok, _} = PinnedVersions.resolve(ref, viewer(theirs))
    end

    test "resolves a row that holds for every tenant, and does not guess between two" do
      org = org()
      shared = revision!(nil, "sox", "1", %{content_hash: "shared"})
      ref = ref!(:revision, shared)
      stamped = ref!(:stamped, shared)
      assert {:ok, %{org: nil}} = PinnedVersions.resolve(ref, viewer(org))

      revision!(org, "sox", "1", %{content_hash: "own"})
      assert PinnedVersions.resolve(ref, viewer(org)) == :ambiguous
      # The content hash tells them apart.
      assert {:ok, %{org: nil}} = PinnedVersions.resolve(stamped, viewer(org))
    end

    test "finds a past temporal version by the instant it started" do
      viewer = viewer(org())

      [t1, t2, t3] = [
        ~U[2026-01-01 00:00:00Z],
        ~U[2026-02-01 00:00:00Z],
        ~U[2026-03-01 00:00:00Z]
      ]

      v1 = Ash.create!(Status, %{id: 1, name: "a"}, as_of: t1)
      v2 = Ash.update!(v1, %{name: "b", secret: true}, as_of: t2)
      v3 = Ash.update!(v2, %{name: "c", secret: false}, as_of: t3)

      assert {:ok, %{name: "a"}} = PinnedVersions.resolve(ref!(:status, v1), viewer)
      assert PinnedVersions.resolve(ref!(:status, v2), viewer) == :unreadable
      assert {:ok, %{name: "c"}} = PinnedVersions.resolve(ref!(:status, v3), viewer)

      # Valid at that instant, but no version starts there.
      between = new!(:status, "1", "2026-01-15T00:00:00.000000Z")
      assert PinnedVersions.resolve(between, viewer) == :missing
    end
  end

  describe "dependencies/3" do
    defp dependencies(note, viewer),
      do: PinnedVersions.dependencies(PinnedVersions.fetch(:note), note, viewer)

    defp referencing(org, references),
      do: note!(org, 1, %{key: "parent", body: %{"references" => references}})

    test "says of each direct dependency whether it is pinned" do
      org = org()
      pinned = ref!(:note, note!(org, 1))
      hidden = ref!(:revision, revision!(org, "sox", "1", %{status: :retired}))
      missing = new!(:note, "intake", 9, "h9")
      changed = new!(:note, "intake", 1, "old")
      hashless = new!(:note, "intake", 1)
      unknown = new!(:nothing, "k", 1)

      references = [
        pinned,
        hidden,
        missing,
        changed,
        hashless,
        unknown,
        {:note, "intake"},
        {"note", "intake"},
        {:tool, "search"},
        {nil, "x"}
      ]

      assert {:ok, found} = dependencies(referencing(org, references), viewer(org))
      assert Enum.map(found, & &1.reference) == references

      assert Enum.map(found, &{&1.status, &1.reason}) == [
               {:pinned, nil},
               {:unreadable, nil},
               {:missing, nil},
               {:unpinned, :content_mismatch},
               {:unpinned, :unverified},
               {:unpinned, :unknown_type},
               {:unpinned, :name_only},
               {:unpinned, :name_only},
               {:unpinned, :unknown_type},
               {:unpinned, :unknown_type}
             ]
    end

    test "is unpinned when two rows answer to the ref" do
      org = org()
      ref = ref!(:revision, revision!(nil, "sox", "1"))
      revision!(org, "sox", "1")

      assert {:ok, [%{status: :unpinned, reason: :ambiguous}]} =
               dependencies(referencing(org, [ref]), viewer(org))
    end

    test "tells no dependencies from none declared" do
      org = org()
      assert dependencies(referencing(org, []), viewer(org)) == {:ok, []}

      assert PinnedVersions.dependencies(
               PinnedVersions.fetch(:revision),
               revision!(org, "sox", "1"),
               viewer(org)
             ) == :undeclared
    end

    test "fails, never passes, when the references cannot be read off the record" do
      org = org()
      viewer = viewer(org)

      assert dependencies(note!(org, 1, %{body: %{"raise" => "broken"}}), viewer) ==
               {:failed, "broken"}

      assert dependencies(referencing(org, nil), viewer) == {:failed, {:unexpected, nil}}

      assert dependencies(referencing(org, [{:note, "a"}, "note:a@1"]), viewer) ==
               {:failed, {:unexpected, "note:a@1"}}
    end

    test "a header keeps naming references as {kind, name}" do
      org = org()
      references = [new!(:note, "intake", 1, "h1"), new!("other", "k", 1), {:tool, "search"}]
      note = referencing(org, references)

      assert PinnedVersions.header(PinnedVersions.fetch(:note), note, viewer(org)).references ==
               [{:note, "intake"}, {"other", "k"}, {:tool, "search"}]
    end
  end
end
