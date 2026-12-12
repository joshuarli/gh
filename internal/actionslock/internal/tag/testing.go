package tag

import (
	"testing"

	"github.com/cli/cli/v2/internal/actionslock/internal/ghapi"
	"github.com/cli/cli/v2/internal/actionslock/internal/ghapi/httpmock"
)

// NewListerForTest builds a Lister wired to a mock registry.
func NewListerForTest(t *testing.T, reg *httpmock.Registry) *Lister {
	t.Helper()
	client, err := ghapi.New("github.com", ghapi.WithClientTransport(reg))
	if err != nil {
		t.Fatalf("ghapi.New: %v", err)
	}
	return NewLister(client)
}
