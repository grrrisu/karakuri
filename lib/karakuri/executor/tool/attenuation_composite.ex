defmodule Karakuri.Executor.Tool.AttenuationComposite do
  @moduledoc """
  Optical level measurement of one port through the OMA Attenuation API,
  built as a composite of `template@1`, `http@1`, `json@1` and `callback@1`.
  Same input and output as `Tool.AttenuationElixir`, so the two can be
  compared side by side.

  The definition is data. This module only adds what a definition can't
  hold: URLs and credentials from config, and a callback key unique to the call.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.Workflow.Step

  @impl true
  def execute(%{device: device, port: port})
      when is_binary(device) and device != "" and is_binary(port) and port != "" do
    config = Application.fetch_env!(:karakuri, :attenuation)
    callback_key = "attenuation-#{System.unique_integer([:positive])}"

    args = %{
      device: device,
      port: port,
      measurements_url: "#{config[:api_url]}/optical_level_measurements",
      callback_key: callback_key,
      callback_url: "#{config[:callback_url]}/#{callback_key}",
      auth: config[:auth],
      timeout: config[:timeout]
    }

    Tool.Composite.run(definition(), args)
  end

  def execute(_input), do: {:error, "device and port are required"}

  def definition() do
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
            url: {:args, :measurements_url},
            body: {:ref, "request_body", :text},
            auth: {:args, :auth}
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
          name: "details_url",
          tool: Tool.Template,
          input: %{
            template: "{a}/{b}",
            a: {:args, :measurements_url},
            b: {:ref, "measurement_id", :value}
          }
        },
        %Step{
          name: "details",
          tool: Tool.Http,
          input: %{url: {:ref, "details_url", :text}, auth: {:args, :auth}}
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
