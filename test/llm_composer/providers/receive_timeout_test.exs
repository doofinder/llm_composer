defmodule LlmComposer.Providers.ReceiveTimeoutTest do
  # Not async: swaps the global :tesla_adapter application env.
  use ExUnit.Case, async: false

  alias LlmComposer.Message
  alias LlmComposer.Providers.Google
  alias LlmComposer.Providers.Ollama
  alias LlmComposer.Providers.OpenRouter

  defmodule CapturingAdapter do
    @moduledoc false
    @behaviour Tesla.Adapter

    @impl Tesla.Adapter
    def call(env, _opts) do
      pid = Application.fetch_env!(:llm_composer, :receive_timeout_test_pid)
      send(pid, {:adapter_opts, env.opts[:adapter]})
      {:ok, %{env | status: 400, body: %{}}}
    end
  end

  setup do
    original = Application.get_env(:llm_composer, :tesla_adapter)
    Application.put_env(:llm_composer, :tesla_adapter, {CapturingAdapter, []})
    Application.put_env(:llm_composer, :receive_timeout_test_pid, self())

    on_exit(fn ->
      Application.delete_env(:llm_composer, :receive_timeout_test_pid)

      if is_nil(original) do
        Application.delete_env(:llm_composer, :tesla_adapter)
      else
        Application.put_env(:llm_composer, :tesla_adapter, original)
      end
    end)

    :ok
  end

  @messages [%Message{type: :user, content: "hi"}]

  for {provider, opts} <- [
        {Google, [model: "gemini-2.5-flash", api_key: "test-key", url: "http://localhost"]},
        {OpenRouter, [model: "some/model", api_key: "test-key", url: "http://localhost"]},
        {Ollama, [model: "llama3.2", url: "http://localhost"]}
      ] do
    test "#{inspect(provider)} forwards the configured timeout as receive_timeout" do
      _ = unquote(provider).run(@messages, nil, [timeout: 123_456] ++ unquote(opts))

      assert_received {:adapter_opts, adapter_opts}
      assert adapter_opts[:receive_timeout] == 123_456
    end

    test "#{inspect(provider)} forwards the default timeout as receive_timeout when none is given" do
      _ = unquote(provider).run(@messages, nil, unquote(opts))

      assert_received {:adapter_opts, adapter_opts}
      assert adapter_opts[:receive_timeout] == 50_000
    end
  end
end
