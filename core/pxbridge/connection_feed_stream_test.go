package pxbridge

import (
	"context"
	"encoding/json"
	"net"
	"slices"
	"testing"
	"time"

	"github.com/sagernet/sing-box/daemon"
	"github.com/sagernet/sing-box/experimental/libbox"
	"google.golang.org/grpc"
	"google.golang.org/protobuf/types/known/emptypb"
)

// Exercise the real libbox event iterator and reducer, including the private
// chainList and an ID reused after a reset. No installed tunnel is involved.
func TestConnectionFeedRoundTripsAStartedServiceSubscription(t *testing.T) {
	const id = "same"
	now := time.Now().UnixMilli()
	batches := []*daemon.ConnectionEvents{
		{Reset_: true, Events: []*daemon.ConnectionEvent{{Id: id, Connection: &daemon.Connection{Id: id, CreatedAt: now, ChainList: []string{"proxy", "node"}, UplinkTotal: 10}}}},
		{Events: []*daemon.ConnectionEvent{{Type: daemon.ConnectionEventType_CONNECTION_EVENT_UPDATE, Id: id, UplinkDelta: 5, DownlinkDelta: 7}}},
		{Events: []*daemon.ConnectionEvent{{Type: daemon.ConnectionEventType_CONNECTION_EVENT_CLOSED, Id: id, ClosedAt: now}}},
		{Reset_: true, Events: []*daemon.ConnectionEvent{{Id: id, Connection: &daemon.Connection{Id: id, CreatedAt: now, Outbound: "replacement"}}}},
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	srv := grpc.NewServer()
	daemon.RegisterStartedServiceServer(srv, &feedServer{batches: batches})
	go srv.Serve(listener)
	t.Cleanup(srv.Stop)
	sub := &feedSubscriber{events: make(chan *libbox.ConnectionEvents, len(batches))}
	options := &libbox.CommandClientOptions{StatusInterval: int64(time.Second)}
	options.AddCommand(libbox.CommandConnections)
	client, err := libbox.NewRemoteCommandClient(sub, options, &libbox.RemoteConnectionOptions{URL: listener.Addr().String()})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = client.Disconnect() })
	if err := client.Connect(); err != nil {
		t.Fatal(err)
	}
	feed := NewConnectionFeed()
	for i := range batches {
		select {
		case e := <-sub.events:
			feed.Apply(e)
		case <-time.After(5 * time.Second):
			t.Fatal("timed out waiting for a connection batch")
		}
		if i == 0 {
			continue
		} // NEW + UPDATE before the first sample; neither can be lost.
		var rows []connectionRow
		if err := json.Unmarshal(feed.TakeSnapshot(), &rows); err != nil || len(rows) != 1 {
			t.Fatalf("batch %d: %+v, %v", i, rows, err)
		}
		r := rows[0]
		if r.ID != id || r.CreatedAt != now {
			t.Fatalf("wrong identity: %+v", r)
		}
		switch i {
		case 1:
			if r.IsClosed || r.UplinkTotal != 15 || r.DownlinkTotal != 7 || r.Uplink != 5 || r.Downlink != 7 || !slices.Equal(r.Chain, []string{"proxy", "node"}) {
				t.Fatalf("lost an update: %+v", r)
			}
		case 2:
			if !r.IsClosed || r.UplinkTotal != 15 || r.DownlinkTotal != 7 || r.Uplink != 0 || r.Downlink != 0 {
				t.Fatalf("incorrect close: %+v", r)
			}
		case 3:
			if r.IsClosed || r.Outbound != "replacement" || r.UplinkTotal != 0 || len(r.Chain) != 0 {
				t.Fatalf("stale row survived reset: %+v", r)
			}
		}
	}
}

type feedServer struct {
	daemon.UnimplementedStartedServiceServer
	batches []*daemon.ConnectionEvents
}

func (*feedServer) GetStartedAt(context.Context, *emptypb.Empty) (*daemon.StartedAt, error) {
	return &daemon.StartedAt{}, nil
}
func (s *feedServer) SubscribeConnections(_ *daemon.SubscribeConnectionsRequest, stream grpc.ServerStreamingServer[daemon.ConnectionEvents]) error {
	for _, b := range s.batches {
		if err := stream.Send(b); err != nil {
			return err
		}
	}
	return nil
}

type feedSubscriber struct {
	libbox.CommandClientHandler
	events chan *libbox.ConnectionEvents
}

func (*feedSubscriber) Connected()                                         {}
func (*feedSubscriber) Disconnected(string)                                {}
func (s *feedSubscriber) WriteConnectionEvents(e *libbox.ConnectionEvents) { s.events <- e }
