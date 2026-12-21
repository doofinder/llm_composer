defmodule LlmComposer.Providers.UtilsTest do
  use ExUnit.Case, async: true

  alias LlmComposer.FunctionCall
  alias LlmComposer.Message
  alias LlmComposer.Providers.Utils

  describe "map_messages/2 with :google provider" do
    test "uses original parts when metadata has original with parts" do
      original_parts = [
        %{"text" => "Let me help", "thought_signature" => "abc123"},
        %{"functionCall" => %{"name" => "search", "args" => %{"q" => "test"}}}
      ]

      messages = [
        %Message{
          type: :assistant,
          content: "Let me help",
          metadata: %{original: %{"parts" => original_parts, "role" => "model"}}
        }
      ]

      [result] = Utils.map_messages(messages, :google)

      assert result == %{"role" => "model", "parts" => original_parts}
    end

    test "falls back to building parts when metadata has no original" do
      messages = [
        %Message{type: :assistant, content: "Hello", metadata: %{}}
      ]

      [result] = Utils.map_messages(messages, :google)

      assert result == %{"role" => "model", "parts" => [%{"text" => "Hello"}]}
    end

    test "falls back to building parts when original has no parts key" do
      messages = [
        %Message{
          type: :assistant,
          content: "Hello",
          metadata: %{original: %{"role" => "model"}}
        }
      ]

      [result] = Utils.map_messages(messages, :google)

      assert result == %{"role" => "model", "parts" => [%{"text" => "Hello"}]}
    end

    test "falls back to building parts with tool calls when original is nil" do
      messages = [
        %Message{
          type: :assistant,
          content: "",
          function_calls: [
            %FunctionCall{name: "search", arguments: %{"q" => "test"}}
          ],
          metadata: %{original: nil}
        }
      ]

      [result] = Utils.map_messages(messages, :google)

      assert result == %{
               "role" => "model",
               "parts" => [
                 %{"functionCall" => %{"name" => "search", "args" => %{"q" => "test"}}}
               ]
             }
    end
  end

  test "get_req_opts returns finch stream adapter when configured adapter is finch" do
    original = Application.get_env(:llm_composer, :tesla_adapter)

    Application.put_env(:llm_composer, :tesla_adapter, {Tesla.Adapter.Finch, name: MyFinch})

    on_exit(fn ->
      if is_nil(original) do
        Application.delete_env(:llm_composer, :tesla_adapter)
      else
        Application.put_env(:llm_composer, :tesla_adapter, original)
      end
    end)

    assert Utils.get_req_opts(stream_response: true) == [
             adapter: [response: :stream, receive_timeout: 50_000]
           ]
  end

  test "get_req_opts returns mint stream adapter when configured adapter is mint" do
    original = Application.get_env(:llm_composer, :tesla_adapter)

    Application.put_env(:llm_composer, :tesla_adapter, Tesla.Adapter.Mint)

    on_exit(fn ->
      if is_nil(original) do
        Application.delete_env(:llm_composer, :tesla_adapter)
      else
        Application.put_env(:llm_composer, :tesla_adapter, original)
      end
    end)

    assert Utils.get_req_opts(stream_response: true) == [
             adapter: [body_as: :stream, receive_timeout: 50_000]
           ]
  end

  test "get_req_opts only carries receive_timeout when stream_response not set" do
    assert Utils.get_req_opts([]) == [adapter: [receive_timeout: 50_000]]
    assert Utils.get_req_opts(timeout: 90_000) == [adapter: [receive_timeout: 90_000]]
  end

  test "merge_request_params adds new keys" do
    base = %{model: "gpt-4", temperature: 0.7}
    req_params = %{max_tokens: 1000}

    result = Utils.merge_request_params(base, req_params)

    assert result == %{model: "gpt-4", temperature: 0.7, max_tokens: 1000}
  end

  test "merge_request_params overrides existing keys" do
    base = %{model: "gpt-4", temperature: 0.7}
    req_params = %{temperature: 0.9}

    result = Utils.merge_request_params(base, req_params)

    assert result == %{model: "gpt-4", temperature: 0.9}
  end

  test "merge_request_params deep merges generationConfig" do
    base = %{
      generationConfig: %{
        responseMimeType: "application/json",
        responseJsonSchema: %{"type" => "object"}
      }
    }

    req_params = %{
      generationConfig: %{
        thinkingConfig: %{thinkingLevel: "low"},
        temperature: 0.8
      }
    }

    result = Utils.merge_request_params(base, req_params)

    assert result.generationConfig.responseMimeType == "application/json"
    assert result.generationConfig.responseJsonSchema["type"] == "object"
    assert result.generationConfig.thinkingConfig.thinkingLevel == "low"
    assert result.generationConfig.temperature == 0.8
  end

  test "merge_request_params deep merges additionalConfig" do
    base = %{
      additionalConfig: %{
        key1: "value1"
      }
    }

    req_params = %{
      additionalConfig: %{
        key2: "value2"
      }
    }

    result = Utils.merge_request_params(base, req_params)

    assert result.additionalConfig.key1 == "value1"
    assert result.additionalConfig.key2 == "value2"
  end

  test "merge_request_params overrides nested values in generationConfig" do
    base = %{
      generationConfig: %{
        temperature: 0.7,
        topP: 0.9
      }
    }

    req_params = %{
      generationConfig: %{
        temperature: 0.2
      }
    }

    result = Utils.merge_request_params(base, req_params)

    assert result.generationConfig.temperature == 0.2
    assert result.generationConfig.topP == 0.9
  end

  test "merge_request_params handles empty req_params" do
    base = %{model: "gpt-4", temperature: 0.7}

    result = Utils.merge_request_params(base, %{})

    assert result == %{model: "gpt-4", temperature: 0.7}
  end

  test "merge_request_params merges response_schema generationConfig with request_params" do
    base = %{
      generationConfig: %{
        responseMimeType: "application/json",
        responseJsonSchema: %{
          "type" => "object",
          "properties" => %{"answer" => %{"type" => "string"}}
        }
      }
    }

    req_params = %{
      generationConfig: %{
        maxOutputTokens: 8192
      }
    }

    result = Utils.merge_request_params(base, req_params)

    assert result.generationConfig.responseMimeType == "application/json"
    assert result.generationConfig.responseJsonSchema["type"] == "object"
    assert result.generationConfig.responseJsonSchema["properties"]["answer"]["type"] == "string"
    assert result.generationConfig.maxOutputTokens == 8192
  end
end
