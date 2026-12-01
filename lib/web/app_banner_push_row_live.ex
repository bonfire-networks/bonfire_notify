defmodule Bonfire.Notify.AppBannerPushRowLive do
  @moduledoc """
  The push notifications row of the app card (`Bonfire.UI.Common.AppBannerLive`), which mounts it from its `rows` config.

  Only the browser knows whether push can still be offered (`Notification.permission` never asked, push available), so `AppBannerPushRowHook` works it out and sends `push_row`; until then this renders an empty, hidden shell. The row is `Bonfire.Notify.Settings.PushNotificationsLive` in its compact form, the one component that asks the browser and stores the subscription, mounted only once the hook says it applies, since on every page it would cost a round-trip per load for people who already decided.
  """
  use Bonfire.UI.Common.Web, :stateful_component

  @doc "Whether this instance can send web push at all (VAPID keys), which the browser cannot know."
  data configured, :boolean, default: false

  data push, :boolean, default: false

  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign(:configured, Bonfire.Notify.WebPush.configured?())}
  end

  def handle_event("push_row", params, socket) do
    {:noreply,
     assign(socket,
       # push needs someone to subscribe
       push:
         params["push"] == true and socket.assigns.configured and
           not is_nil(current_user(socket.assigns))
     )}
  end
end
