package pxbridge

import (
	"encoding/json"
	"fmt"
	"slices"
	"testing"

	"github.com/sagernet/sing-box/experimental/libbox"
)

// A counting source at the real libbox boundary: even when the last array is
// right, projecting a fresh array on *every* event must fail the test.
type countedConnections struct {
	events            []*libbox.ConnectionEvents
	sorts, iterations int
	sorted            []*libbox.Connection
}

func (s *countedConnections) ApplyEvents(e *libbox.ConnectionEvents) {
	s.events = append(s.events, e)
	if e.Reset {
		s.sorted = nil
	}
}
func (s *countedConnections) SortByDate() { s.sorts++ }
func (s *countedConnections) Iterator() libbox.ConnectionIterator {
	s.iterations++
	it := connectionIterator(s.sorted)
	return &it
}

type connectionIterator []*libbox.Connection

func (it *connectionIterator) HasNext() bool            { return len(*it) > 0 }
func (it *connectionIterator) Next() *libbox.Connection { c := (*it)[0]; *it = (*it)[1:]; return c }

func TestConnectionFeedSamplesBurstsWithoutDroppingDeltas(t *testing.T) {
	s := &countedConnections{sorted: []*libbox.Connection{{ID: "first"}}}
	f := ConnectionFeed{source: s}
	f.Apply(nil)
	if f.TakeSnapshot() != nil {
		t.Fatal("an idle subscription produced a snapshot")
	}
	var sent []*libbox.ConnectionEvents
	for range 64 {
		e := new(libbox.ConnectionEvents)
		sent = append(sent, e)
		f.Apply(e)
	}
	if !slices.Equal(s.events, sent) {
		t.Fatal("a batch was dropped or reordered")
	}
	if s.iterations != 0 || s.sorts != 0 {
		t.Errorf("projected the entire table before a sample: sorts=%d reads=%d", s.sorts, s.iterations)
	}
	var got []connectionRow
	if err := json.Unmarshal(f.TakeSnapshot(), &got); err != nil || len(got) != 1 || got[0].ID != "first" {
		t.Fatalf("missing first snapshot: %+v, %v", got, err)
	}
	if f.TakeSnapshot() != nil || s.iterations != 1 || s.sorts != 1 {
		t.Fatal("a burst must materialize exactly one snapshot")
	}
	f.Apply(&libbox.ConnectionEvents{Reset: true})
	if got := string(f.TakeSnapshot()); got != "[]" {
		t.Fatalf("reset must publish an empty array, got %q", got)
	}
	real := NewConnectionFeed()
	real.Apply(&libbox.ConnectionEvents{Reset: true})
	if string(real.TakeSnapshot()) != "[]" {
		t.Fatal("real libbox reset did not publish the empty table")
	}
}

func TestConnectionFeedKeepsActiveRowsPastTheClosedLimit(t *testing.T) {
	for _, n := range []int{0, 1, closedConnectionCapacity, closedConnectionCapacity + 7} {
		s := new(countedConnections)
		var ids []string
		for i := range n {
			c := &libbox.Connection{ID: fmt.Sprint(i), ClosedAt: 123, CreatedAt: 100}
			s.sorted = append(s.sorted, c)
			if i < closedConnectionCapacity {
				ids = append(ids, c.ID)
			}
		}
		const big = int64(1<<53 + 1)
		s.sorted = append(s.sorted, &libbox.Connection{ID: "active", Destination: "192.0.2.1:443", Domain: "example.org", CreatedAt: 1234, UplinkTotal: big, DownlinkTotal: 128, Uplink: 2, Downlink: 3, Outbound: "proxy", OutboundType: "selector", Rule: "r", Network: "tcp", ProcessInfo: &libbox.ProcessInfo{ProcessPath: "/Applications/Example.app"}})
		ids = append(ids, "active")
		f := ConnectionFeed{source: s}
		f.Apply(&libbox.ConnectionEvents{})
		var got []connectionRow
		if err := json.Unmarshal(f.TakeSnapshot(), &got); err != nil {
			t.Fatal(err)
		}
		if len(got) != len(ids) {
			t.Fatalf("%d closed: got %d rows, want %d", n, len(got), len(ids))
		}
		for i, id := range ids {
			if got[i].ID != id || got[i].IsClosed != (id != "active") {
				t.Fatal("changed the order or dropped an active row")
			}
		}
		a := got[len(got)-1]
		if a.Process != "Example" || a.Destination != "example.org:443" || a.Chain == nil || a.CreatedAt != 1234 || a.UplinkTotal != big || a.DownlinkTotal != 128 || a.Uplink != 2 || a.Downlink != 3 || a.Rule != "r" || a.Outbound != "proxy" || a.OutboundType != "selector" || a.Network != "tcp" {
			t.Fatalf("incorrect projected fields: %+v", a)
		}
	}
}
