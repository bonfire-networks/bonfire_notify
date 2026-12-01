defmodule Bonfire.Notify.AppBannerTest do
  @moduledoc "The push row this extension adds to the app card (`Bonfire.UI.Common.AppBannerLive`), as the layout mounts it on every page."
  use Bonfire.Notify.ConnCase, async: false

  @row "#app-banner-push-row"
  @push_settings "#push-settings-app-banner-push-settings"

  defp dashboard do
    user = fake_user!()
    {:ok, view, _html} = live(conn(user: user, account: user.account), "/dashboard")
    view
  end

  describe "with push configured" do
    setup do
      configure_web_push()
      {:ok, view: dashboard()}
    end

    test "is an empty, hidden shell until its hook sends whether it applies", %{view: view} do
      assert has_element?(view, @row)
      refute has_element?(view, "#{@row}[data-app-banner-row]")
      refute has_element?(view, @push_settings)
    end

    test "shows the push offer once its hook says it applies", %{view: view} do
      view |> element(@row) |> render_hook("push_row", %{"push" => true})

      assert has_element?(view, "#{@row}[data-app-banner-row]")
      assert has_element?(view, "#{@row} button[phx-click=enable_push]")
      assert has_element?(view, ~s(#{@row} [data-app-banner-dismiss="push"]))
    end

    test "goes again when its hook says it no longer applies", %{view: view} do
      view |> element(@row) |> render_hook("push_row", %{"push" => true})
      view |> element(@row) |> render_hook("push_row", %{})

      refute has_element?(view, "#{@row}[data-app-banner-row]")
      refute has_element?(view, @push_settings)
    end
  end

  test "never shows the push row without VAPID keys" do
    previous = Application.get_all_env(:ex_nudge)
    Application.put_env(:ex_nudge, :vapid_public_key, nil)
    Application.put_env(:ex_nudge, :vapid_private_key, nil)

    on_exit(fn ->
      Enum.each(previous, fn {key, value} -> Application.put_env(:ex_nudge, key, value) end)
    end)

    view = dashboard()
    view |> element(@row) |> render_hook("push_row", %{"push" => true})

    refute has_element?(view, @push_settings)
  end
end
