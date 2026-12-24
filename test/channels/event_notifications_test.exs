defmodule Bonfire.Notify.EventNotificationsTest do
  @moduledoc """
  What a push says about an event, in the words of the notifications page: an invitation reads "invited you to", an answer "is going to", and the event's name comes with it. A like or a reply reads as it always did.

  An answer or an invitation is stored as an edge, and what it was for is told by that edge, so the push has to see it as the page does.
  """
  use Bonfire.Notify.DataCase, async: false

  if !Bonfire.Common.Extend.extension_enabled?(:bonfire_gatherings),
    do: @moduletag(skip: "needs events, from `bonfire_gatherings`")

  use Bonfire.Common.E

  alias Bonfire.Notify.WebPush
  alias Bonfire.Gatherings.Events
  alias Bonfire.Gatherings.RSVPs

  setup do
    configure_web_push()

    organiser = Bonfire.Me.Fake.fake_user!()
    guest = Bonfire.Me.Fake.fake_user!()

    {:ok, _} =
      WebPush.subscribe(
        organiser.id,
        valid_push_subscription_map("https://push.bonfire.local/organiser")
      )

    {:ok, _} =
      WebPush.subscribe(
        guest.id,
        valid_push_subscription_map("https://push.bonfire.local/guest")
      )

    {:ok, event} =
      Events.create(
        current_user: organiser,
        boundary: "public",
        membership: "open",
        event_attrs: %{
          post_content: %{name: "Harvest Supper"},
          time_span: %{
            has_beginning: DateTime.add(DateTime.utc_now(), 3600, :second),
            has_end: DateTime.add(DateTime.utc_now(), 7200, :second)
          }
        }
      )

    # creating the event can notify too, which is not what these tests are about
    run_queue()
    flush_pushes()

    {:ok, organiser: organiser, guest: guest, event: event}
  end

  defp run_queue,
    do:
      Oban.drain_queue(Bonfire.Common.TestInstanceRepo.oban_name(),
        queue: :notify,
        with_recursion: true
      )

  defp flush_pushes do
    receive do
      {:web_push_sent, _, _, _} -> flush_pushes()
    after
      0 -> :ok
    end
  end

  defp pushed_text do
    assert_receive {:web_push_sent, _subscription, payload, _opts}
    inspect(payload)
  end

  test "an invitation to an event says who invited you to it", %{
    organiser: organiser,
    guest: guest,
    event: event
  } do
    assert {:ok, _} = RSVPs.invite(organiser, guest, event)
    run_queue()

    text = pushed_text()
    assert text =~ "invited you to"
    assert text =~ "Harvest Supper"
  end

  test "an answer to an event says who is going to it", %{
    organiser: organiser,
    guest: guest,
    event: event
  } do
    assert {:ok, _} = RSVPs.answer(guest, event, :going)
    run_queue()

    text = pushed_text()
    assert text =~ "is going to"
    assert text =~ "Harvest Supper"
    assert organiser.id
  end

  test "a like still reads as a like", %{organiser: organiser, guest: guest} do
    {:ok, post} =
      Bonfire.Posts.publish(
        current_user: organiser,
        post_attrs: %{post_content: %{html_body: "something to like"}},
        boundary: "public"
      )

    run_queue()
    flush_pushes()

    assert {:ok, _} = Bonfire.Social.Likes.like(guest, post)
    run_queue()

    text = pushed_text()
    assert text =~ "liked"
    refute text =~ "invited you to"
    refute text =~ "is going to"
  end
end
