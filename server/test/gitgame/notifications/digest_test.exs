defmodule GitGame.Notifications.DigestTest do
  use GitGame.DataCase
  alias GitGame.Notifications.Digest

  test "a digest cut off by a restart is given up, not sent again" do
    %{id: id} = Oban.insert!(Digest.new(%{}))
    job = from(j in Oban.Job, where: j.id == ^id)
    long_ago = DateTime.add(DateTime.utc_now(), -3600, :second)

    Repo.update_all(job,
      set: [state: "executing", attempt: 1, attempted_at: long_ago, scheduled_at: long_ago]
    )

    # the plugin that puts back what a restart cut off, as the deployment runs it, only looking more often
    plugins = Application.fetch_env!(:gitgame, Oban)[:plugins]
    {plugin, opts} = List.keyfind(plugins, Oban.Plugins.Lifeline, 0)

    start_supervised!(
      {Oban,
       name: __MODULE__,
       repo: Repo,
       queues: false,
       peer: Oban.Peers.Isolated,
       notifier: Oban.Notifiers.Isolated,
       plugins: [{plugin, Keyword.put(opts, :interval, 20)}]}
    )

    state =
      Enum.find_value(1..100, fn _ ->
        Process.sleep(20)
        with "executing" <- Repo.one!(job).state, do: nil
      end)

    assert state == "discarded"
  end
end
