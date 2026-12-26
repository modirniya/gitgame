defmodule GitGame.Beta do
  @moduledoc """
  What the beta records for the playtest it stands in for (ADR-0002), beyond each game's own log: that a player came
  back, and from where, and that someone opened a replay. Marked by the server as it answers, never sent by the
  client, and never shown to players. `mix gitgame.beta_report` reads these and the logs together.
  """
  import Ecto.Query
  alias GitGame.{Counts, Repo}
  alias GitGame.Beta.Mark
  alias GitGame.Players.Player

  # Where a visit can say it came from. Anything else counts as coming back unprompted, which is the point: a visit
  # can't be made to look prompted by a made-up source.
  @sources ~w(notification email digest)

  @doc """
  `player` opened the game today; `via` is where from, if a notification brought them (M10). `pay` is asked before
  anything is marked (`GitGame.Budget`): if it refuses, nothing is, and nobody notices.
  """
  def visit(%Player{id: id}, via \\ nil, pay \\ fn -> :ok end) do
    via = if(via in @sources, do: via)
    mark(%{kind: "visit", player_id: id, game_id: nil, via: via}, pay)
  end

  @doc "Someone opened a day of `game_id`'s replay: marked once a day for each player, and once for all signed out."
  def replay(player, game_id, pay \\ fn -> :ok end),
    do: mark(%{kind: "replay", player_id: player && player.id, game_id: game_id}, pay)

  # At most one of each a day. The unique indexes see to it for a player, but can't tell one nobody from another, so
  # of those who come at the same moment the first to be counted marks it.
  defp mark(attrs, pay) do
    mark = struct(Mark, Map.put(attrs, :day, Date.utc_today()))

    if not marked?(mark) and first?(mark) and pay.() == :ok,
      do: Repo.insert(mark, on_conflict: :nothing)

    :ok
  end

  defp marked?(%Mark{kind: kind, day: day, player_id: player_id, game_id: game_id}) do
    marks = from m in Mark, where: m.kind == ^kind and m.day == ^day

    marks =
      if player_id,
        do: where(marks, [m], m.player_id == ^player_id),
        else: where(marks, [m], is_nil(m.player_id))

    Repo.exists?(if game_id, do: where(marks, [m], m.game_id == ^game_id), else: marks)
  end

  defp first?(%Mark{player_id: nil, game_id: game_id}),
    do: Counts.add({:replay, game_id}, 1, 24 * 3600) == 1

  defp first?(_mark), do: true
end
