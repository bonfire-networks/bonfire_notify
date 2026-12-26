defmodule Bonfire.Notify.Web.StreamingControllerTest do
  @moduledoc """
  Tests for the SSE streaming controller API.

  Calls the controller directly with a test conn, broadcasts PubSub
  messages, then sends :stop_streaming to get the conn back and read
  the accumulated SSE chunks from the Plug test adapter.

  Run with: just test extensions/bonfire_notify/test/api/streaming_test.exs
  """

  use Bonfire.Notify.ConnCase, async: false

  alias Bonfire.Me.Fake
  alias Bonfire.Social.Feeds
  alias Bonfire.Notify.Web.StreamingController

  @moduletag :streaming

  setup do
    account = Fake.fake_account!()
    me = Fake.fake_user!(account)

    {:ok, me: me}
  end

  # Builds a GET conn with :current_user assigned (simulating the auth pipeline).
  defp streaming_conn(user) do
    Phoenix.ConnTest.build_conn(:get, "/api/v1-bonfire/streaming")
    |> Plug.Conn.assign(:current_user, user)
  end

  # Starts the controller in a Task. Returns {task, topic} so the test
  # can broadcast PubSub messages and then call stop_and_read_chunks/1.
  defp start_streaming(user) do
    conn = streaming_conn(user)
    topic = notification_topic(user)

    task =
      Task.async(fn ->
        StreamingController.stream(conn, %{})
      end)

    await_subscribed(task, user)

    {task, topic}
  end

  # Waits until the controller listens to the user's feeds, so nothing the test broadcasts is missed. The unseen count is the last topic it subscribes to.
  defp await_subscribed(task, user) do
    assert_receive {:plug_conn, :sent}, 2_000

    last_topic = "unseen_count:#{notification_topic(user)}"

    assert eventually(fn -> last_topic in Registry.keys(Bonfire.Common.PubSub, task.pid) end),
           "the controller did not subscribe to the user's feeds"
  end

  # Sends :stop_streaming to break the controller's receive loop,
  # awaits the Task, and returns the accumulated SSE chunk data.
  # Needs no wait first: what this process broadcast is already in the controller's mailbox, ahead of :stop_streaming.
  defp stop_and_read_chunks(task) do
    send(task.pid, :stop_streaming)
    conn = Task.await(task, 5_000)

    # The Plug test adapter accumulates chunks in adapter state
    {_, %{chunks: chunks}} = conn.adapter
    chunks
  end

  # Returns the notification feed topic string for a user.
  defp notification_topic(user) do
    feed_id = Feeds.my_feed_id(:notifications, user)
    assert feed_id, "user should have a notification feed"
    to_string(feed_id)
  end

  # Parses SSE chunks into a list of {event_type, decoded_data} tuples.
  defp parse_sse_events(chunks) do
    chunks
    |> String.split("\n\n", trim: true)
    |> Enum.flat_map(fn block ->
      lines = String.split(block, "\n", trim: true)

      event =
        Enum.find_value(lines, fn
          "event: " <> type -> type
          _ -> nil
        end)

      data =
        Enum.find_value(lines, fn
          "data: " <> json -> json
          _ -> nil
        end)

      if event && data do
        case Jason.decode(data) do
          {:ok, decoded} -> [{event, decoded}]
          _ -> []
        end
      else
        []
      end
    end)
  end

  describe "GET /api/v1/streaming/health" do
    test "returns 200 OK as plain text" do
      response =
        Phoenix.ConnTest.build_conn(:get, "/api/v1/streaming/health")
        |> Bonfire.Notify.Web.StreamingController.health(%{})

      assert response.status == 200
      assert response.resp_body == "OK"

      assert Plug.Conn.get_resp_header(response, "content-type")
             |> Enum.any?(&(&1 =~ "text/plain"))
    end
  end

  describe "GET /api/v1/streaming (standard Mastodon path)" do
    test "streams SSE events on the standard path", %{me: me} do
      conn =
        Phoenix.ConnTest.build_conn(:get, "/api/v1/streaming")
        |> Plug.Conn.assign(:current_user, me)

      task =
        Task.async(fn ->
          StreamingController.stream(conn, %{})
        end)

      assert_receive {:plug_conn, :sent}, 2_000

      send(task.pid, :stop_streaming)
      result_conn = Task.await(task, 5_000)

      assert result_conn.status == 200
      assert result_conn.state == :chunked

      assert Plug.Conn.get_resp_header(result_conn, "content-type")
             |> Enum.any?(&(&1 =~ "text/event-stream"))
    end
  end

  describe "SSE response headers" do
    test "returns 200 chunked with text/event-stream content type", %{me: me} do
      conn = streaming_conn(me)

      task =
        Task.async(fn ->
          StreamingController.stream(conn, %{})
        end)

      assert_receive {:plug_conn, :sent}, 2_000

      send(task.pid, :stop_streaming)
      result_conn = Task.await(task, 5_000)

      assert result_conn.status == 200
      assert result_conn.state == :chunked

      assert Plug.Conn.get_resp_header(result_conn, "content-type")
             |> Enum.any?(&(&1 =~ "text/event-stream"))

      assert Plug.Conn.get_resp_header(result_conn, "cache-control") == ["no-cache"]
      assert Plug.Conn.get_resp_header(result_conn, "x-accel-buffering") == ["no"]
    end
  end

  describe "SSE notification event from PubSub broadcast" do
    test "formats notification as SSE event: notification with correct JSON", %{me: me} do
      {task, topic} = start_streaming(me)

      Phoenix.PubSub.broadcast(
        Bonfire.Common.PubSub,
        topic,
        {Bonfire.UI.Common.Notifications,
         %{
           title: "New mention",
           message: "Alice mentioned you",
           url: "/post/42",
           icon: "https://example.com/avatar.png"
         }}
      )

      chunks = stop_and_read_chunks(task)

      # Verify SSE wire format
      assert chunks =~ "event: notification\n"
      assert chunks =~ "data: "

      events = parse_sse_events(chunks)

      assert Enum.any?(events, fn {type, data} ->
               type == "notification" and
                 data["title"] == "New mention" and
                 data["body"] == "Alice mentioned you" and
                 data["url"] == "/post/42" and
                 data["icon"] == "https://example.com/avatar.png"
             end)
    end

    test "formats DM as SSE event: message with thread_id", %{me: me} do
      {task, topic} = start_streaming(me)

      Phoenix.PubSub.broadcast(
        Bonfire.Common.PubSub,
        topic,
        {:new_message, %{feed_ids: [topic], thread_id: "thread_xyz"}}
      )

      chunks = stop_and_read_chunks(task)

      assert chunks =~ "event: message\n"

      events = parse_sse_events(chunks)

      assert Enum.any?(events, fn {type, data} ->
               type == "message" and
                 data["type"] == "message" and
                 data["thread_id"] == "thread_xyz"
             end)
    end
  end

  describe "SSE events from real social actions" do
    test "like triggers an SSE notification event for the post author", %{me: me} do
      {task, _topic} = start_streaming(me)

      liker = Fake.fake_user!(Fake.fake_account!())

      {:ok, post} =
        Bonfire.Posts.publish(
          current_user: me,
          post_attrs: %{post_content: %{html_body: "<p>A likeable post</p>"}},
          boundary: "public"
        )

      assert {:ok, _like} = Bonfire.Social.Likes.like(liker, post)

      # a like is an edge, whose fan-out is queued, and live delivery (`Bonfire.Notify.Live`) is one of its channels: run the job as the queue would
      for job <- Oban.Testing.all_enqueued(Bonfire.Common.Repo, worker: Bonfire.Notify.Worker),
          job.args["op"] == "fan_out" do
        Bonfire.Notify.Worker.perform(job)
      end

      chunks = stop_and_read_chunks(task)

      events = parse_sse_events(chunks)

      assert Enum.any?(events, fn {type, data} ->
               type == "notification" and (data["title"] || data["body"])
             end),
             "Expected a notification SSE event with title or body, got: #{inspect(events)}"
    end

    test "DM triggers an SSE message event for the recipient", %{me: me} do
      sender = Fake.fake_user!(Fake.fake_account!())
      inbox_feed_id = Feeds.my_feed_id(:inbox, me)

      if inbox_feed_id do
        conn = streaming_conn(me)

        # Subscribe the controller's process to the inbox feed too
        # (simulating a controller that listens to both notification + inbox)
        task =
          Task.async(fn ->
            Phoenix.PubSub.subscribe(
              Bonfire.Common.PubSub,
              to_string(inbox_feed_id)
            )

            StreamingController.stream(conn, %{})
          end)

        await_subscribed(task, me)

        {:ok, _message} =
          Bonfire.Messages.send(
            sender,
            %{post_content: %{html_body: "Hey, this is a private message!"}},
            [me.id]
          )

        chunks = stop_and_read_chunks(task)

        events = parse_sse_events(chunks)

        assert Enum.any?(events, fn {type, data} ->
                 type == "message" and data["type"] == "message"
               end),
               "Expected a message SSE event, got: #{inspect(events)}"
      end
    end
  end
end
