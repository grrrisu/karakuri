defmodule Karakuri.Executor.Tool do
  @moduledoc """
  Behaviour for executor tools.

  `definition/0` describes the tool: the compiler validates specs against it,
  and the designer's prompt is generated from it. See `Karakuri.Toolbox`.
  """
  @callback execute(input :: map()) :: {:ok, map()} | {:error, any()}

  @doc """
  The tool's catalog entry: `key`, `description`, `input` (keyword list of
  params), `output` (map of fields), `deterministic?`, `side_effects?`,
  `example` (a spec step) and optionally `designer?`.
  """
  @callback definition() :: map()
end
