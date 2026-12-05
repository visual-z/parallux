package pxbridge

import (
	"encoding/json"
	"path/filepath"
	"strings"
	"sync"

	"github.com/sagernet/sing-box/experimental/libbox"
)

// Why 500: the app keeps a few hundred closed rows for its history filter,
// never at the expense of an active row (the original CoreSession limit).
const closedConnectionCapacity = 500

type connectionSource interface {
	ApplyEvents(*libbox.ConnectionEvents)
	SortByDate()
	Iterator() libbox.ConnectionIterator
}

// ConnectionFeed belongs to a single command-client subscription. libbox owns
// reset, traffic delta, close, expiry, and ordering semantics for both targets.
type ConnectionFeed struct {
	mu     sync.Mutex
	source connectionSource
	dirty  bool
}

func NewConnectionFeed() *ConnectionFeed { return &ConnectionFeed{source: libbox.NewConnections()} }

func (f *ConnectionFeed) Apply(events *libbox.ConnectionEvents) {
	if events == nil {
		return
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	f.source.ApplyEvents(events)
	f.dirty = true
}

// TakeSnapshot returns nil when nothing changed, but [] after a reset to an
// empty table. Capture immutable values under the lock; encoding them need not
// block the next event. Only strings, integers, bools and string slices occur.
func (f *ConnectionFeed) TakeSnapshot() []byte {
	f.mu.Lock()
	if !f.dirty {
		f.mu.Unlock()
		return nil
	}
	rows := f.rows()
	f.dirty = false
	f.mu.Unlock()
	data, _ := json.Marshal(rows)
	return data
}

type connectionRow struct {
	ID            string   `json:"id"`
	Process       string   `json:"process"`
	Destination   string   `json:"destination"`
	Rule          string   `json:"rule"`
	Outbound      string   `json:"outbound"`
	Chain         []string `json:"chain"`
	Network       string   `json:"network"`
	UplinkTotal   int64    `json:"uplinkTotal"`
	DownlinkTotal int64    `json:"downlinkTotal"`
	CreatedAt     int64    `json:"createdAt"`
	IsClosed      bool     `json:"isClosed"`
	Uplink        int64    `json:"uplink"`
	Downlink      int64    `json:"downlink"`
	OutboundType  string   `json:"outboundType"`
}

func (f *ConnectionFeed) rows() []connectionRow {
	f.source.SortByDate()
	rows := make([]connectionRow, 0)
	closed := 0
	for it := f.source.Iterator(); it.HasNext(); {
		c := it.Next()
		if c.ClosedAt > 0 {
			if closed >= closedConnectionCapacity {
				continue
			}
			closed++
		}
		process := ""
		if p := c.ProcessInfo; p != nil && p.ProcessPath != "" {
			process = filepath.Base(p.ProcessPath)
			if ext := filepath.Ext(process); ext != process {
				process = strings.TrimSuffix(process, ext)
			}
		}
		chain := make([]string, 0)
		for tags := c.Chain(); tags.HasNext(); {
			chain = append(chain, tags.Next())
		}
		rows = append(rows, connectionRow{
			ID: c.ID, Process: process, Destination: c.DisplayDestination(),
			Rule: c.Rule, Outbound: c.Outbound, OutboundType: c.OutboundType, Chain: chain,
			Network: c.Network, CreatedAt: c.CreatedAt, IsClosed: c.ClosedAt > 0,
			UplinkTotal: c.UplinkTotal, DownlinkTotal: c.DownlinkTotal,
			Uplink: c.Uplink, Downlink: c.Downlink,
		})
	}
	return rows
}
