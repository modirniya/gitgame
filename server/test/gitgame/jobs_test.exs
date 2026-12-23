defmodule GitGame.JobsTest do
  @moduledoc """
  What the deployment's Oban plugins do for jobs, run with the options in `config/config.exs`: one the server was
  running when it died runs again, and finished ones don't pile up.
  """
  use GitGame.DataCase
  use Oban.Testing, repo: GitGame.Repo
  alias GitGame.Games
  alias GitGame.Games.CloseDay

  # the plugin as the deployment configures it, only looking more often than once a minute
  defp run_plugin(plugin) do
    plugins = Application.fetch_env!(:gitgame, Oban)[:plugins]
    {_, opts} = List.keyfind(plugins, plugin, 0)

    start_supervised!(
      {Oban,
       name: __MODULE__,
       repo: Repo,
       queues: false,
       peer: Oban.Peers.Isolated,
       notifier: Oban.Notifiers.Isolated,
       plugins: [{plugin, Keyword.put(opts, :interval, 20)}]}
    )
  end

  defp job(id), do: Repo.one!(from j in Oban.Job, where: j.args["game_id"] == ^id)
  defp ago(seconds), do: DateTime.add(DateTime.utc_now(), -seconds, :second)

  defp set(id, changes),
    do: Repo.update_all(from(j in Oban.Job, where: j.args["game_id"] == ^id), set: changes)

  defp eventually(check, tries \\ 100) do
    cond do
      check.() -> :ok
      tries == 0 -> flunk("it never happened")
      true -> Process.sleep(20) && eventually(check, tries - 1)
    end
  end

  test "a deadline whose server died while closing the day is run again" do
    {:ok, %{id: id}} = Games.create(["ana", "raj"])
    {:ok, %{id: running}} = Games.create(["ana", "raj"])
    set(id, state: "executing", attempt: 1, attempted_at: ago(600), scheduled_at: ago(600))
    set(running, state: "executing", attempt: 1, attempted_at: ago(1), scheduled_at: ago(1))

    run_plugin(Oban.Plugins.Lifeline)
    eventually(fn -> job(id).state == "available" end)
    # one that has only just started may still be running: it is left alone
    assert job(running).state == "executing"

    assert :ok = perform_job(CloseDay, job(id).args)
    {:ok, %{game: game}} = Games.load(id)
    assert game.day == 2
  end

  test "a finished job is forgotten after a week, and not before" do
    {:ok, %{id: old}} = Games.create(["ana", "raj"])
    {:ok, %{id: recent}} = Games.create(["ana", "raj"])
    {:ok, %{id: waiting}} = Games.create(["ana", "raj"])
    day = 24 * 3600
    set(old, state: "completed", completed_at: ago(8 * day), scheduled_at: ago(8 * day))
    set(recent, state: "completed", completed_at: ago(6 * day), scheduled_at: ago(6 * day))

    run_plugin(Oban.Plugins.Pruner)
    gone? = fn id -> not Repo.exists?(from j in Oban.Job, where: j.args["game_id"] == ^id) end
    eventually(fn -> gone?.(old) end)
    refute gone?.(recent)
    refute gone?.(waiting)
  end
end
