defmodule Bonfire.Notify.BellTouchTargetTest do
  @moduledoc """
  The hit-area span is absolutely positioned, so the bell button needs `touch-target-expanded` to anchor it, whatever `button_class` the caller passes.
  """
  use Bonfire.Notify.ConnCase, async: true

  import Phoenix.LiveViewTest

  for enabled <- [false, true] do
    test "button keeps touch-target-expanded with a caller class (enabled: #{enabled})" do
      html =
        render_component(Bonfire.Notify.Web.BellButtonLive,
          id: "bell_test",
          enabled: unquote(enabled),
          object: %{id: Needle.UID.generate()},
          button_class: "btn btn-ghost btn-circle custom-caller-class",
          __context__: %{current_user_id: Needle.UID.generate()}
        )

      # the class of the element directly holding the hit-area span
      [_, class] =
        Regex.run(
          ~r/<\w+\b[^>]*\bclass="([^"]*)"[^>]*>\s*<span class="touch-target-hit-area"/,
          html
        ) ||
          flunk("no element holds the hit-area span in: #{html}")

      assert class =~ "custom-caller-class"
      assert class =~ "touch-target-expanded"
    end
  end
end
