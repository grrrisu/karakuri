defmodule Karakuri.Executor.Workflow do
  @moduledoc """
  A workflow definition: a name, one input, steps and an output.

  `output` is either one ref (`{:args, name}` or `{:ref, step, field}`), or
  named refs, `[{name, ref}]` in the order they are shown, names as strings.
  A run's output is then the ref's value, or a map from name to value.
  """
  defstruct name: nil, steps: [], input: nil, output: nil

  @type t :: %__MODULE__{}

  defmodule Step do
    defstruct name: nil, tool: nil, input: %{}, output: %{}
  end

  def example_extract_number() do
    step1 = %Step{
      name: "sentence",
      tool: Karakuri.Executor.Tool.Regex,
      input: %{text: {:args, "text"}, pattern: "I sat at my desk[^.]+."}
    }

    step2 = %Step{
      name: "quote",
      tool: Karakuri.Executor.Tool.Regex,
      input: %{text: {:ref, "sentence", :match}, pattern: "\"(.+?)\""}
    }

    step3 = %Step{
      name: "number",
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
  Measures the optical levels of one port through the OMA Attenuation API
  (`api: "oma"`, the mock on this server by default) with generic tools only.
  Input: `{"device": "ipd-504", "port": "2"}`.

  The callback key and URL come from `callback_url@1`, so concurrent runs each
  get their own callback.
  """
  def example_oma_attenuation() do
    timeout = Application.fetch_env!(:karakuri, :attenuation)[:timeout]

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
        name: "callback",
        tool: Karakuri.Executor.Tool.CallbackUrl,
        input: %{}
      },
      %Step{
        name: "request_body",
        tool: Karakuri.Executor.Tool.Template,
        input: %{
          template:
            ~s({"optical_level_measurement": {"access_device": {a}, "access_interface": {b}, ) <>
              ~s("callback_url": {c}}}),
          encoding: "json",
          a: {:ref, "device", :value},
          b: {:ref, "port", :value},
          c: {:ref, "callback", :url}
        }
      },
      %Step{
        name: "start_measurement",
        tool: Karakuri.Executor.Tool.Http,
        input: %{
          method: "POST",
          api: "oma",
          path: "/optical_level_measurements",
          body: {:ref, "request_body", :text}
        }
      },
      %Step{
        name: "measurement_done",
        tool: Karakuri.Executor.Tool.Callback,
        input: %{key: {:ref, "callback", :key}, timeout: timeout}
      },
      %Step{
        name: "measurement_id",
        tool: Karakuri.Executor.Tool.Json,
        input: %{json: {:ref, "measurement_done", :params}, paths: "optical_level_measurement_id"}
      },
      %Step{
        name: "details_path",
        tool: Karakuri.Executor.Tool.Template,
        input: %{
          template: "/optical_level_measurements/{a}",
          a: {:ref, "measurement_id", :value}
        }
      },
      %Step{
        name: "details",
        tool: Karakuri.Executor.Tool.Http,
        input: %{api: "oma", path: {:ref, "details_path", :text}}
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
      output: [
        {"rx_levels", {:ref, "measure", :rx}},
        {"statuses", {:ref, "measure", :status_messages}},
        {"measurement_id", {:ref, "measure", :measurement_id}}
      ],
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
