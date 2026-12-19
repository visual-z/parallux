package aggregate

import "testing"

func TestClosingOldAggregatePreservesReplacement(t *testing.T) {
	start := func() *Outbound {
		return startAggregate(t, Options{Mode: ModeBalance, Links: []string{"a", "b"}}, newFakeLink("a", false), newFakeLink("b", false))
	}
	old, current := start(), start()
	old.Close()
	if got, ok := registry.Load(current.Tag()); !ok || got != current {
		t.Fatal("closing the old instance removed the replacement")
	}
	current.Close()
	if _, ok := registry.Load(current.Tag()); ok {
		t.Fatal("current instance leaked")
	}
}
