defmodule LlmComposer.ProviderResponse.Parser.Google do
  @moduledoc false

  alias LlmComposer.Cost.CostAssembler
  alias LlmComposer.FunctionCallExtractors
  alias LlmComposer.LlmResponse
  alias LlmComposer.Message
  require Logger

  @spec parse({:ok | :error, any()}, atom(), keyword()) ::
          {:ok, LlmResponse.t()} | {:error, term()}
  def parse({:error, %{body: body}}, _provider, _opts), do: {:error, body}

  def parse({:error, resp}, _provider, _opts), do: {:error, resp}

  def parse({:ok, %{response: stream}} = raw_result, :google, _opts) when is_function(stream) do
    {:ok,
     LlmResponse.new(%{
       provider: :google,
       status: :ok,
       stream: stream,
       raw: raw_result
     })}
  end

  def parse({:ok, %{response: %Stream{} = stream}} = raw_result, :google, _opts) do
    {:ok,
     LlmResponse.new(%{
       provider: :google,
       status: :ok,
       stream: stream,
       raw: raw_result
     })}
  end

  def parse({:ok, %{response: response}}, :google, opts) do
    case response["candidates"] do
      [first_candidate | _] ->
        content = first_candidate["content"]

        {message_content, reasoning} = extract_text_and_reasoning(content["parts"])

        role =
          case content["role"] do
            "model" -> :assistant
            other -> String.to_existing_atom(other)
          end

        {input_tokens, output_tokens, cached_tokens} =
          CostAssembler.extract_tokens(:google, response)

        reasoning_tokens = get_in(response, ["usageMetadata", "thoughtsTokenCount"])
        cost_info = CostAssembler.get_cost_info(:google, response, opts)

        main_response = %{
          Message.new(role, message_content, %{original: content})
          | function_calls: FunctionCallExtractors.from_google_parts(content),
            reasoning: reasoning
        }

        {:ok,
         LlmResponse.new(%{
           provider_model: Keyword.get(opts, :model),
           provider: :google,
           status: :ok,
           main_response: main_response,
           input_tokens: input_tokens,
           output_tokens: output_tokens,
           cached_tokens: cached_tokens,
           cost_info: cost_info,
           raw: response,
           reasoning_tokens: reasoning_tokens
         })}

      _no_candidates ->
        Logger.warning("[google] response had no candidates: #{inspect(response)}")

        {:error,
         %{
           reason: :missing_candidates,
           provider: :google,
           response: response
         }}
    end
  end

  def parse(result, provider, _opts) do
    {:error,
     %{
       reason: :unhandled_response_format,
       provider: provider,
       response: result
     }}
  end

  # Thought parts (`"thought" => true`) carry the reasoning summary, the rest is the answer.
  # Same split as the stream parser.
  defp extract_text_and_reasoning(parts) when is_list(parts) do
    {thought_parts, text_parts} = Enum.split_with(parts, &Map.get(&1, "thought"))
    raw_text = Enum.map_join(text_parts, "", &Map.get(&1, "text", ""))
    raw_reasoning = Enum.map_join(thought_parts, "", &Map.get(&1, "text", ""))

    text = if raw_text == "", do: nil, else: raw_text
    reasoning = if raw_reasoning == "", do: nil, else: raw_reasoning

    {text, reasoning}
  end

  defp extract_text_and_reasoning(_parts), do: {nil, nil}
end
