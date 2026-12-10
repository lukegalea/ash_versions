# SPDX-FileCopyrightText: 2026 ash_versions contributors <https://github.com/lukegalea/ash_versions>
#
# SPDX-License-Identifier: MIT

defmodule AshVersions.HelpersTest do
  @moduledoc """
  The shared helpers: `AshVersions.Pins`, `Change.length/4` and
  `Change.from/1`, `AshVersions.Differ.Wrapper`, `AshVersions.ContentHash`.
  """

  use ExUnit.Case, async: true

  alias AshVersions.{Change, ContentHash, Differ, Pins}

  defmodule TestDiffer do
    @moduledoc false

    def diff(old, new),
      do: [%{aspect: :fields, kind: :changed, subject: "a", option: nil, from: old.a, to: new.a}]
  end

  describe "Pins.stale?/2" do
    test "empty pins are stale" do
      assert Pins.stale?(%{}, %{"source" => 1})
    end

    test "a key absent from current is stale" do
      assert Pins.stale?(%{"target" => 1}, %{"source" => 1})
    end

    test "a key at another version is stale" do
      assert Pins.stale?(%{"source" => 1}, %{"source" => 2})
    end

    test "a nil pin is stale" do
      assert Pins.stale?(%{"source" => nil}, %{"source" => 1})
    end

    test "matching pins are not stale" do
      refute Pins.stale?(%{"source" => 1, "target" => 2}, %{
               "source" => 1,
               "target" => 2,
               "extra" => 3
             })
    end
  end

  describe "Change.length/4" do
    test "one length change when the lengths differ" do
      assert [
               %Change{
                 aspect: :text,
                 kind: :changed,
                 subject: "body",
                 option: "length",
                 from: 5,
                 to: 8
               }
             ] =
               Change.length(:text, "short", "longer!!", "body")
    end

    test "no change when the lengths are equal" do
      assert [] = Change.length(:text, "same!", "other", nil)
    end
  end

  describe "Change.from/1" do
    test "a Change passes through" do
      change = %Change{aspect: :fields, kind: :added, to: 1}
      assert Change.from(change) == change
    end

    test "a map with the Change fields becomes a Change" do
      assert %Change{aspect: :fields, kind: :removed, from: "x"} =
               Change.from(%{aspect: :fields, kind: :removed, from: "x"})
    end

    test "a struct with the Change fields becomes a Change" do
      plain =
        Map.merge(%{__struct__: Package.Change}, %{
          aspect: :steps,
          kind: :changed,
          subject: "s",
          option: "length",
          from: 1,
          to: 2
        })

      assert %Change{
               aspect: :steps,
               kind: :changed,
               subject: "s",
               option: "length",
               from: 1,
               to: 2
             } =
               Change.from(plain)
    end
  end

  describe "Differ.Wrapper" do
    defmodule BareList do
      @behaviour Differ

      use AshVersions.Differ.Wrapper,
        diff: AshVersions.HelpersTest.TestDiffer,
        aspects: [fields: "Fields"]

      def override_aspects, do: aspects()
    end

    defmodule OkTuple do
      @behaviour Differ

      use AshVersions.Differ.Wrapper,
        diff: fn old, new -> {:ok, TestDiffer.diff(old, new)} end,
        aspects: [fields: "Fields", rules: "Rules"]
    end

    defmodule Erroring do
      @behaviour Differ

      use AshVersions.Differ.Wrapper,
        diff: fn _old, _new -> {:error, :undecodable} end,
        aspects: [fields: "Fields"]
    end

    defmodule Mapped do
      @behaviour Differ

      use AshVersions.Differ.Wrapper,
        diff: fn old, new -> {:ok, TestDiffer.diff(old, new)} end,
        aspects: [fields: "Fields"],
        map: fn change -> %{change | subject: "rendered " <> change.subject} end
    end

    test "aspects/0 returns the list exactly as given" do
      assert [fields: "Fields", rules: "Rules"] = OkTuple.aspects()
      assert [fields: "Fields"] = BareList.override_aspects()
    end

    test "a bare list from the package diff is wrapped" do
      old = %{a: 1}

      assert {:ok, [%Change{aspect: :fields, kind: :changed, from: 1, to: 2}]} =
               BareList.diff(old, %{a: 2}, [])
    end

    test "an {:ok, changes} result is wrapped" do
      assert {:ok, [%Change{kind: :changed, from: 1, to: 3}]} = OkTuple.diff(%{a: 1}, %{a: 3}, [])
    end

    test "an {:error, reason} passes through" do
      assert {:error, :undecodable} = Erroring.diff(%{}, %{}, [])
    end

    test "the map fun renders each change before it becomes a Change" do
      assert {:ok, [%Change{subject: "rendered a"}]} = Mapped.diff(%{a: 1}, %{a: 2}, [])
    end
  end

  describe "ContentHash" do
    test "compute/1 is lowercase hex sha256 of the Jason encoding" do
      expected =
        :crypto.hash(:sha256, ~s({"a":1})) |> Base.encode16(case: :lower)

      assert ContentHash.compute(%{"a" => 1}) == expected
    end

    test "problems/3 is empty while the hash matches" do
      record = %{body: %{"q" => 1}, stamp: ContentHash.compute(%{body: %{"q" => 1}})}

      assert {:ok, []} = ContentHash.problems(record, :stamp, [:body])
    end

    test "problems/3 names the fields when the hash no longer matches" do
      record = %{body: %{"q" => 1}, stamp: ContentHash.compute(%{"q" => 1})}
      record = %{record | body: %{"q" => 2}}

      assert {:ok, ["the stored hash no longer matches [:body]"]} =
               ContentHash.problems(record, :stamp, [:body])
    end
  end
end
