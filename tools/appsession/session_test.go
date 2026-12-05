//go:build darwin && appsession

// A wire peer for the *built app's* CoreSession. Separate from libbox unit
// tests: those don't execute Swift isolation checks or cross the gomobile ABI.
package appsession

import (
	"context"
	"fmt"
	"net"
	"os"
	"os/exec"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing-box/daemon"
	"google.golang.org/grpc"
	"google.golang.org/protobuf/types/known/emptypb"
)

func TestTheBuiltAppCanOpenSampleAndCloseItsCommandStreams(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	service := new(sessionService)
	server := grpc.NewServer()
	daemon.RegisterStartedServiceServer(server, service)
	go server.Serve(listener)
	t.Cleanup(server.Stop)
	// Three sample waits, a quiet tick and time for dyld and the final close.
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, os.Getenv("PARALLUX_SESSION_PROBE"), listener.Addr().String()).CombinedOutput()
	if err != nil {
		t.Fatalf("built CoreSession subprocess (%d wire subscriptions): %v: %s", service.subscriptions.Load(), err, out)
	}
	if ctx.Err() != nil || service.subscriptions.Load() != 3 || service.valid.Load() != 1 || service.invalid.Load() != 0 {
		t.Fatalf("subscriptions=%d valid mode writes=%d invalid=%d", service.subscriptions.Load(), service.valid.Load(), service.invalid.Load())
	}
}

type sessionService struct {
	daemon.UnimplementedStartedServiceServer
	subscriptions, valid, invalid atomic.Int32
}

func (*sessionService) GetStartedAt(context.Context, *emptypb.Empty) (*daemon.StartedAt, error) {
	return &daemon.StartedAt{}, nil
}
func (*sessionService) GetClashModeStatus(context.Context, *emptypb.Empty) (*daemon.ClashModeStatus, error) {
	return &daemon.ClashModeStatus{CurrentMode: "Rule", ModeList: []string{"Rule", "Custom"}}, nil
}
func (s *sessionService) SetClashMode(_ context.Context, m *daemon.ClashMode) (*emptypb.Empty, error) {
	if m.Mode == "Custom" {
		s.valid.Add(1)
	} else {
		s.invalid.Add(1)
	}
	return &emptypb.Empty{}, nil
}
func (*sessionService) SubscribeStatus(_ *daemon.SubscribeStatusRequest, c grpc.ServerStreamingServer[daemon.Status]) error {
	<-c.Context().Done()
	return nil
}
func (*sessionService) SubscribeGroups(_ *emptypb.Empty, c grpc.ServerStreamingServer[daemon.Groups]) error {
	<-c.Context().Done()
	return nil
}
func (*sessionService) SubscribeClashMode(_ *emptypb.Empty, c grpc.ServerStreamingServer[daemon.ClashMode]) error {
	<-c.Context().Done()
	return nil
}
func (s *sessionService) SubscribeConnections(_ *daemon.SubscribeConnectionsRequest, c grpc.ServerStreamingServer[daemon.ConnectionEvents]) error {
	id := fmt.Sprintf("row-%d", s.subscriptions.Add(1))
	row := &daemon.Connection{Id: id, CreatedAt: time.Now().UnixMilli(), UplinkTotal: 10, ChainList: []string{"proxy", "node"}}
	if err := c.Send(&daemon.ConnectionEvents{Reset_: true, Events: []*daemon.ConnectionEvent{{Id: id, Connection: row}}}); err != nil {
		return err
	}
	for range 64 {
		if err := c.Send(&daemon.ConnectionEvents{Events: []*daemon.ConnectionEvent{{Id: id, Type: daemon.ConnectionEventType_CONNECTION_EVENT_UPDATE, UplinkDelta: 1, DownlinkDelta: 7}}}); err != nil {
			return err
		}
	}
	<-c.Context().Done()
	return nil
}
