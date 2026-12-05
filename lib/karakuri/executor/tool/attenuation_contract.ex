defmodule Karakuri.Executor.Tool.AttenuationContract do
  @moduledoc """
  The definition the two attenuation tools share: `AttenuationComposite` and
  `AttenuationElixir` are interchangeable implementations, compared side by
  side, so they have the same input and output.
  """

  @doc "The tool definition under `key`, its description ending in `implementation`."
  def definition(key, implementation) do
    %{
      key: key,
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
end
