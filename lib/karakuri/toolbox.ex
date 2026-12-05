defmodule Karakuri.Toolbox do
  @moduledoc """
  The tool catalog: the single description of every tool, read by the compiler
  and by the designer's prompt.

  Every entry declares:

    * `deterministic?` - the same input always gives the same output. False
      for anything that calls another system or makes up values.
    * `side_effects?` - running it changes or consumes something outside the
      run (a POST, a callback). A dry run runs these for real.
    * `designer?` (optional, default true) - false hides the tool from the
      designer agent. The compiler still accepts it.
  """

  def catalog do
    [
      %{
        key: "regex@1",
        module: Karakuri.Executor.Tool.Regex,
        deterministic?: true,
        side_effects?: false,
        description: "Regular expression tool, uses a pattern to match text",
        input: [
          pattern: [
            type: :string,
            required: true,
            doc: "PCRE pattern. Escape backslashes in JSON: \\\\d+"
          ],
          text: [
            type: :string,
            required: true,
            doc: "Text to search. Usually a ref to a previous step's output."
          ]
        ],
        output: %{
          match: [
            type: :string,
            doc:
              "With one capture group, the group; with none, the whole match. More than one group is an error."
          ]
        },
        example: %{
          name: "find_total",
          tool: "regex@1",
          input: %{text: ["args", "text"], pattern: "Total:\\s*([0-9.,]+)"}
        }
      },
      %{
        key: "http@1",
        module: Karakuri.Executor.Tool.Http,
        deterministic?: false,
        side_effects?: true,
        description:
          "HTTP client. Sends one request and returns the response body as a string. A non-2xx status fails the step.",
        input: [
          url: [type: :string, required: true, doc: "Full URL including query string."],
          method: [
            type: :string,
            required: false,
            doc: "GET (default), POST, PUT, PATCH or DELETE."
          ],
          body: [
            type: :any,
            required: false,
            doc: "Request body: a JSON string or a JSON object. Sent as application/json."
          ],
          auth: [
            type: :string,
            required: false,
            doc:
              "Name of configured credentials, e.g. \"oma\". Never put secrets in the workflow."
          ]
        ],
        output: %{
          status: [type: :integer, doc: "HTTP status code."],
          body: [type: :string, doc: "Response body as a string."]
        },
        example: %{
          name: "start_measurement",
          tool: "http@1",
          input: %{
            method: "POST",
            url: "#{attenuation(:api_url)}/optical_level_measurements",
            body: ["args", "request"],
            auth: "oma"
          }
        }
      },
      %{
        key: "json@1",
        module: Karakuri.Executor.Tool.Json,
        deterministic?: true,
        side_effects?: false,
        description: "Reads one or more values out of JSON.",
        input: [
          json: [
            type: :any,
            required: true,
            doc: "A JSON string, or a JSON object/array such as a callback's params."
          ],
          paths: [
            type: :string,
            required: true,
            doc:
              "One path, or several separated by commas. Dot-separated: keys select from objects, numbers index arrays, * takes every array element. E.g. \"a.items.0.id, a.items.*.name\"."
          ]
        ],
        output: %{
          value: [type: :any, doc: "Value at the first path."],
          values: [type: :list, doc: "Values at all paths, in order."]
        },
        example: %{
          name: "measurement_id",
          tool: "json@1",
          input: %{
            json: ["ref", "start_measurement", "body"],
            paths: "optical_level_measurement_id"
          }
        }
      },
      %{
        key: "callback@1",
        module: Karakuri.Executor.Tool.Callback,
        deterministic?: false,
        side_effects?: true,
        description:
          "Waits for an inbound request to /callbacks/<key> on this server and returns its params. Pass #{attenuation(:callback_url)}/<key> as the callback URL to the service in an earlier step; a callback that arrives before this step starts is kept. Take the key from uuid@1, so every run waits for its own callback.",
        input: [
          key: [type: :string, required: true, doc: "Callback key, the last segment of the URL."],
          timeout: [
            type: :integer,
            required: false,
            doc: "Milliseconds to wait, default 60000, at most 600000."
          ]
        ],
        output: %{params: [type: :map, doc: "Query and body params of the callback request."]},
        example: %{
          name: "measurement_done",
          tool: "callback@1",
          input: %{key: ["ref", "callback_key", "uuid"], timeout: 60_000}
        }
      },
      %{
        key: "template@1",
        module: Karakuri.Executor.Tool.Template,
        deterministic?: true,
        side_effects?: false,
        description:
          "Builds a string, e.g. a URL or a JSON request body, by filling the placeholders {a} to {e} in a template with values. Nothing else in the template is special, so JSON braces need no escaping.",
        input:
          [
            template: [
              type: :string,
              required: true,
              doc: "Text with placeholders {a} to {e}. Every placeholder used needs its value."
            ],
            encoding: [
              type: :string,
              required: false,
              doc:
                "How values are inserted: \"text\" (default; objects and arrays as JSON), \"json\" (every value JSON-encoded, strings quoted and escaped: {\"device\": {a}}) or \"url\" (percent-encoded)."
            ]
          ] ++
            for(
              name <- [:a, :b, :c, :d, :e],
              do: {name, [type: :any, required: false, doc: "Value for {#{name}}."]}
            ),
        output: %{text: [type: :string, doc: "The filled-in template."]},
        example: %{
          name: "details_url",
          tool: "template@1",
          input: %{
            template: "#{attenuation(:api_url)}/optical_level_measurements/{a}",
            a: ["ref", "measurement_id", "value"]
          }
        }
      },
      %{
        key: "uuid@1",
        module: Karakuri.Executor.Tool.Uuid,
        deterministic?: false,
        side_effects?: false,
        description:
          "Makes a new random UUID on every run. Use it as a callback key, so each run waits for its own callback.",
        input: [],
        output: %{
          uuid: [
            type: :string,
            doc: "A random UUID, e.g. \"7c9e6679-7425-40de-944b-e07fc1f90ae7\"."
          ]
        },
        example: %{name: "callback_key", tool: "uuid@1", input: %{}}
      },
      %{
        key: "iplan_work_order@1",
        module: Karakuri.Executor.Tool.IplanWorkOrder,
        deterministic?: false,
        side_effects?: false,
        description:
          "Finds the CREATE_FANO work order of a device through the IPlan Work Order API (TMF697). Exactly one work order that isn't cancelled must exist for the hostname.",
        input: [
          hostname: [
            type: :string,
            required: true,
            doc: "Hostname of the device, e.g. \"ipd-mus999-olt-fh-01\"."
          ]
        ],
        output: %{
          work_order: [type: :map, doc: "The TMF697 work order. Read it with tmf_reader@1."],
          id: [type: :string, doc: "Id of the work order."],
          state: [type: :string, doc: "State of the work order, e.g. \"inProgress\"."]
        },
        example: %{
          name: "work_order",
          tool: "iplan_work_order@1",
          input: %{hostname: ["args", "hostname"]}
        }
      },
      %{
        key: "tmf_reader@1",
        module: Karakuri.Executor.Tool.TmfReader,
        deterministic?: true,
        side_effects?: false,
        description: "Reads a property out of a TMF697 work order.",
        input: [
          work_order: [
            type: :any,
            required: true,
            doc: "The work order, e.g. iplan_work_order@1's work_order, or its JSON."
          ],
          property: [
            type: :string,
            required: true,
            doc:
              "What to read. Only \"port\": the first port of the work order that has a value, e.g. \"1.1.1\"."
          ]
        ],
        output: %{value: [type: :any, doc: "The property's value."]},
        example: %{
          name: "port",
          tool: "tmf_reader@1",
          input: %{work_order: ["ref", "work_order", "work_order"], property: "port"}
        }
      },
      attenuation_entry(
        "attenuation_composite@1",
        Karakuri.Executor.Tool.AttenuationComposite,
        "Built from http@1, json@1, template@1 and callback@1."
      ),
      # Decision 8: the agent sees the composite tool only; both run hand-built workflows.
      "attenuation_elixir@1"
      |> attenuation_entry(Karakuri.Executor.Tool.AttenuationElixir, "Written in Elixir.")
      |> Map.put(:designer?, false)
    ]
  end

  # the two attenuation tools are interchangeable implementations, compared side by side
  defp attenuation_entry(key, module, implementation) do
    %{
      key: key,
      module: module,
      deterministic?: false,
      side_effects?: true,
      description:
        "Optical level measurement of one port through the OMA Attenuation API. Requests the measurement, waits for its callback and returns the levels of both site ends. " <>
          implementation,
      input: [
        device: [type: :string, required: true, doc: "Access device, e.g. \"ipd-504\"."],
        port: [type: :string, required: true, doc: "Access interface, e.g. \"2\"."]
      ],
      output: %{
        measurement_id: [type: :integer, doc: "Id of the measurement."],
        results: [
          type: :list,
          doc:
            "One object per site end: site_end, device, port, sfp_type, tx, rx, tx_range_valid, rx_range_valid, status_message, min/max tx/rx."
        ],
        rx: [type: :list, doc: "Rx level per site end, e.g. [\"-13.11\", \"-10.68\"]."],
        status_messages: [
          type: :list,
          doc: "Status per site end, e.g. [\"OK\", \"Rx level out of range\"]."
        ]
      },
      example: %{
        name: "measure",
        tool: key,
        input: %{device: ["ref", "device", "value"], port: ["ref", "port", "value"]}
      }
    }
  end

  def fetch_tool(key) do
    case Enum.find(catalog(), &(&1.key == key)) do
      nil -> :error
      entry -> {:ok, entry}
    end
  end

  def tool_keys, do: Enum.map(catalog(), & &1.key)

  @doc "The entry of the tool implemented by `module`."
  def entry_for_module(module) do
    case Enum.find(catalog(), &(&1.module == module)) do
      nil -> :error
      entry -> {:ok, entry}
    end
  end

  # Examples point at the configured API, so the model copies working URLs.
  defp attenuation(key), do: Application.fetch_env!(:karakuri, :attenuation)[key]
end
