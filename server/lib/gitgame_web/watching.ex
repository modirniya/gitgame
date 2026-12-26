defmodule GitGameWeb.Watching do
  @moduledoc """
  How many live streams are open, for each address, each network and in all: a stream is held for as long as its tab
  is, so unlike a write it is counted while it lasts (`config :gitgame, :streams`). The host refuses connections
  altogether past `fly.toml`'s hard limit, so the streams must leave room for everything else below it.
  """
  alias GitGameWeb.Spending

  def child_spec(_), do: Registry.child_spec(keys: :duplicate, name: __MODULE__)

  @doc "Runs `stream` if `conn` may open one more."
  def watch(conn, stream) do
    keys = [{:address, Spending.address(conn)}, {:network, Spending.network(conn)}, {:all, nil}]
    limits = Application.fetch_env!(:gitgame, :streams)
    for key <- keys, do: {:ok, _} = Registry.register(__MODULE__, key, nil)

    if Enum.all?(keys, fn {kind, _} = key -> open(key) <= limits[kind] end),
      do: stream.(),
      else: {:error, :too_many, "fatal: too many tabs are following games from here"}
  after
    # one connection can carry many requests, so its process may outlive the stream
    for key <- Registry.keys(__MODULE__, self()), do: Registry.unregister(__MODULE__, key)
  end

  defp open(key), do: Registry.count_match(__MODULE__, key, :_)
end
