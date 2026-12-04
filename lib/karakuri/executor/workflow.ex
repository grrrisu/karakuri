defmodule Karakuri.Executor.Workflow do
  defstruct name: nil, steps: [], input: nil, output: nil

  @type t :: %__MODULE__{}

  defmodule Step do
    defstruct name: nil, tool: nil, order: 0, input: %{}, output: %{}
  end

  def example_extract_number() do
    step1 = %Step{
      name: "sentence",
      order: 0,
      tool: Karakuri.Executor.Tool.Regex,
      input: %{text: {:args, "text"}, pattern: "I sat at my desk[^.]+."}
    }

    step2 = %Step{
      name: "quote",
      order: 1,
      tool: Karakuri.Executor.Tool.Regex,
      input: %{text: {:ref, "sentence", :match}, pattern: "\"(.+?)\""}
    }

    step3 = %Step{
      name: "number",
      order: 2,
      tool: Karakuri.Executor.Tool.Regex,
      input: %{text: {:ref, "quote", :match}, pattern: "\\d+"}
    }

    %__MODULE__{
      name: "extract_number",
      input: "text",
      output: {:ref, "number", :match},
      steps: [step1, step2, step3]
    }
  end

  @doc """
  Measures the optical levels of one port through the (mock) OMA Attenuation
  API on this server. Input: `{"device": "ipd-504", "port": "2"}`.
  """
  def example_oma_attenuation() do
    base_url = "http://localhost:4000"

    steps = [
      %Step{
        name: "device",
        tool: Karakuri.Executor.Tool.Json,
        input: %{json: {:args, "request"}, paths: "device"}
      },
      %Step{
        name: "port",
        tool: Karakuri.Executor.Tool.Json,
        input: %{json: {:args, "request"}, paths: "port"}
      },
      %Step{
        name: "request_body",
        tool: Karakuri.Executor.Tool.Template,
        input: %{
          template:
            ~s({"optical_level_measurement": {"access_device": {a}, "access_interface": {b}, ) <>
              ~s("callback_url": "#{base_url}/callbacks/oma"}}),
          encoding: "json",
          a: {:ref, "device", :value},
          b: {:ref, "port", :value}
        }
      },
      %Step{
        name: "start_measurement",
        tool: Karakuri.Executor.Tool.Http,
        input: %{
          method: "POST",
          url: "#{base_url}/api/optical_level_measurements",
          body: {:ref, "request_body", :text},
          auth: "oma"
        }
      },
      %Step{
        name: "measurement_done",
        tool: Karakuri.Executor.Tool.Callback,
        input: %{key: "oma", timeout: 120_000}
      },
      %Step{
        name: "measurement_id",
        tool: Karakuri.Executor.Tool.Json,
        input: %{json: {:ref, "measurement_done", :params}, paths: "optical_level_measurement_id"}
      },
      %Step{
        name: "details_url",
        tool: Karakuri.Executor.Tool.Template,
        input: %{
          template: "#{base_url}/api/optical_level_measurements/{a}",
          a: {:ref, "measurement_id", :value}
        }
      },
      %Step{
        name: "details",
        tool: Karakuri.Executor.Tool.Http,
        input: %{url: {:ref, "details_url", :text}, auth: "oma"}
      },
      %Step{
        name: "levels",
        tool: Karakuri.Executor.Tool.Json,
        input: %{
          json: {:ref, "details", :body},
          paths:
            "optical_level_measurement.optical_level_results.*.rx.0, " <>
              "optical_level_measurement.optical_level_results.*.status_message"
        }
      }
    ]

    %__MODULE__{
      name: "oma_attenuation",
      input: "request",
      output: {:ref, "levels", :values},
      steps: steps
    }
  end

  @doc "The same measurement as `example_oma_attenuation/0` with the composite attenuation tool."
  def example_oma_attenuation_composite() do
    example_oma_attenuation_with(
      "oma_attenuation_composite",
      Karakuri.Executor.Tool.AttenuationComposite
    )
  end

  @doc "The same measurement as `example_oma_attenuation/0` with the Elixir attenuation tool."
  def example_oma_attenuation_elixir() do
    example_oma_attenuation_with(
      "oma_attenuation_elixir",
      Karakuri.Executor.Tool.AttenuationElixir
    )
  end

  defp example_oma_attenuation_with(name, tool) do
    %__MODULE__{
      name: name,
      input: "request",
      output: {:ref, "measure", :status_messages},
      steps: [
        %Step{
          name: "device",
          tool: Karakuri.Executor.Tool.Json,
          input: %{json: {:args, "request"}, paths: "device"}
        },
        %Step{
          name: "port",
          tool: Karakuri.Executor.Tool.Json,
          input: %{json: {:args, "request"}, paths: "port"}
        },
        %Step{
          name: "measure",
          tool: tool,
          input: %{device: {:ref, "device", :value}, port: {:ref, "port", :value}}
        }
      ]
    }
  end
end
