defmodule KarakuriWeb.Router do
  use KarakuriWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {KarakuriWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :api_auth do
    plug :api_basic_auth
  end

  scope "/", KarakuriWeb do
    pipe_through :browser

    live "/", HomeLive, :index
    live "/workflows", WorkflowLive.Index
    live "/workflows/:workflow", WorkflowLive.Show
    live "/designer", DesignerLive.New
    live "/designer/:session_id", DesignerLive.Show
  end

  # Inbound callbacks for the executor's callback@1 tool
  scope "/callbacks", KarakuriWeb do
    pipe_through :api

    post "/:key", CallbackController, :create
  end

  # Mocks of external APIs that workflows can call
  scope "/api", KarakuriWeb.Api do
    pipe_through [:api, :api_auth]

    resources "/optical_level_measurements", OpticalLevelMeasurementController,
      only: [:create, :show]

    get "/tmf-api/workOrderManagement/v5/workOrder", WorkOrderController, :index
    patch "/tmf-api/workOrderManagement/v5/workOrder/:id", WorkOrderController, :update
  end

  # Mock of WLA, which has its own base URL
  scope "/wla", KarakuriWeb.Api do
    pipe_through [:api, :api_auth]

    post "/cip-routes/provisioning/ztd/:hostname/start", WlaController, :start
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:karakuri, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: KarakuriWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  defp api_basic_auth(conn, _opts) do
    Plug.BasicAuth.basic_auth(conn, Application.fetch_env!(:karakuri, :api_basic_auth))
  end
end
