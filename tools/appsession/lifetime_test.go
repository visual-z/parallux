//go:build darwin && appsession

package appsession

import (
	"context"
	"net"
	"os"
	"os/exec"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing-box/daemon"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/stats"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/types/known/emptypb"
)

func TestCommandTransportsCloseBeforeTheBuiltAppExits(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	service := new(lifetimeService)
	server := grpc.NewServer(grpc.StatsHandler(service))
	daemon.RegisterStartedServiceServer(server, service)
	go server.Serve(listener)
	t.Cleanup(server.Stop)
	// The app awaits four model updates; a stalled bridge cannot hang the suite.
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, os.Getenv("PARALLUX_SESSION_PROBE"), "--command-lifetime", listener.Addr().String()).CombinedOutput()
	if err != nil || service.calls.Load() != 5 || !service.checked.Load() {
		t.Fatalf("built app: %v; calls=%d, reached clean checkpoint=%v: %s", err, service.calls.Load(), service.checked.Load(), out)
	}
}

type lifetimeService struct {
	sessionService
	calls, active atomic.Int32
	checked       atomic.Bool
}

func (*lifetimeService) TagConn(ctx context.Context, _ *stats.ConnTagInfo) context.Context {
	return ctx
}
func (*lifetimeService) TagRPC(ctx context.Context, _ *stats.RPCTagInfo) context.Context { return ctx }
func (*lifetimeService) HandleRPC(context.Context, stats.RPCStats)                       {}
func (s *lifetimeService) HandleConn(_ context.Context, event stats.ConnStats) {
	switch event.(type) {
	case *stats.ConnBegin:
		s.active.Add(1)
	case *stats.ConnEnd:
		s.active.Add(-1)
	}
}
func (s *lifetimeService) GetDeprecatedWarnings(context.Context, *emptypb.Empty) (*daemon.DeprecatedWarnings, error) {
	s.calls.Add(1)
	return &daemon.DeprecatedWarnings{Warnings: []*daemon.DeprecatedWarning{{Description: "fixture note"}}}, nil
}
func (s *lifetimeService) CloseAllConnections(context.Context, *emptypb.Empty) (*emptypb.Empty, error) {
	s.calls.Add(1)
	return nil, status.Error(codes.FailedPrecondition, "fixture result")
}
func (s *lifetimeService) StartSTUNTest(_ *daemon.STUNTestRequest, c grpc.ServerStreamingServer[daemon.STUNTestProgress]) error {
	s.calls.Add(1)
	return c.Send(&daemon.STUNTestProgress{IsFinal: true, LatencyMs: 19})
}
func (s *lifetimeService) StartNetworkQualityTest(r *daemon.NetworkQualityTestRequest, c grpc.ServerStreamingServer[daemon.NetworkQualityTestProgress]) error {
	s.calls.Add(1)
	if r.Serial {
		return c.Send(&daemon.NetworkQualityTestProgress{IsFinal: true, DownloadCapacity: 640})
	}
	return status.Error(codes.Unavailable, "fixture result")
}
func (s *lifetimeService) SelectOutbound(ctx context.Context, r *daemon.SelectOutboundRequest) (*emptypb.Empty, error) {
	if r.GroupTag != "checkpoint" || r.OutboundTag != "fixture" {
		return nil, status.Error(codes.InvalidArgument, "unexpected checkpoint")
	}
	// The child's checkpoint connection is still in use. Give pending TCP closes time to reach this side.
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	tick := time.NewTicker(10 * time.Millisecond)
	defer tick.Stop()
	for s.active.Load() != 1 {
		select {
		case <-ctx.Done():
			return nil, status.Errorf(codes.FailedPrecondition, "%d completed command transports still open", s.active.Load()-1)
		case <-tick.C:
		}
	}
	s.checked.Store(true)
	return &emptypb.Empty{}, nil
}
