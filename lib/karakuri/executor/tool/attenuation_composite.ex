defmodule Karakuri.Executor.Tool.AttenuationComposite do
  @moduledoc """
  Optical level measurement of one port through the OMA Attenuation API,
  built as a composite of `template@1`, `http@1`, `json@1` and `callback@1`.
  Same input and output as `Tool.AttenuationElixir`, so the two can be
  compared side by side.

  The definition is data, and calls the API configured as `"oma"` by name.
  This module only adds what a definition can't hold: a callback key unique to
  the call, its URL, and the timeout from config.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Apis
  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Tool.Params
  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.Workflow.Step

  @impl true
  def definition do
    Tool.AttenuationContract.definition(
      "attenuation_composite@1",
      "Built from http@1, json@1, template@1 and callback@1."
    )
  end

  @impl true
  def execute(input) do
    with {:ok, device} <- Params.string(input, :device),
         {:ok, port} <- Params.string(input, :port) do
      callback_key = "attenuation-#{System.unique_integer([:positive])}"

      args = %{
        device: device,
        port: port,
        callback_key: callback_key,
        callback_url: Apis.callback_url(callback_key),
        timeout: Application.fetch_env!(:karakuri, :attenuation)[:timeout]
      }

      Tool.Composite.run(workflow(), args)
    end
  end

  @doc "The workflow this tool runs, see `Tool.Composite`."
  def workflow do
    %Workflow{
      name: "attenuation_composite",
      steps: [
        %Step{
          name: "request_body",
          tool: Tool.Template,
          input: %{
            template:
              ~s({"optical_level_measurement": ) <>
                ~s({"access_device": {a}, "access_interface": {b}, "callback_url": {c}}}),
            encoding: "json",
            a: {:args, :device},
            b: {:args, :port},
            c: {:args, :callback_url}
          }
        },
        %Step{
          name: "start",
          tool: Tool.Http,
          input: %{
            method: "POST",
            api: "oma",
            path: "/optical_level_measurements",
            body: {:ref, "request_body", :text}
          }
        },
        %Step{
          name: "measurement_id",
          tool: Tool.Json,
          input: %{json: {:ref, "start", :body}, paths: "optical_level_measurement_id"}
        },
        %Step{
          name: "done",
          tool: Tool.Callback,
          input: %{key: {:args, :callback_key}, timeout: {:args, :timeout}}
        },
        %Step{
          name: "details_path",
          tool: Tool.Template,
          input: %{
            template: "/optical_level_measurements/{a}",
            a: {:ref, "measurement_id", :value}
          }
        },
        %Step{
          name: "details",
          tool: Tool.Http,
          input: %{api: "oma", path: {:ref, "details_path", :text}}
        },
        %Step{
          name: "results",
          tool: Tool.Json,
          input: %{
            json: {:ref, "details", :body},
            paths: "optical_level_measurement.optical_level_results"
          }
        },
        %Step{
          name: "rx",
          tool: Tool.Json,
          input: %{json: {:ref, "results", :value}, paths: "*.rx.0"}
        },
        %Step{
          name: "status_messages",
          tool: Tool.Json,
          input: %{json: {:ref, "results", :value}, paths: "*.status_message"}
        }
      ],
      output: %{
        measurement_id: {:ref, "measurement_id", :value},
        results: {:ref, "results", :value},
        rx: {:ref, "rx", :value},
        status_messages: {:ref, "status_messages", :value}
      }
    }
  end
end
