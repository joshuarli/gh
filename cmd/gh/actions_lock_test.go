package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestActionsLock(t *testing.T) {
	binary := filepath.Join(t.TempDir(), "gh")
	build := exec.Command("go", "build", "-o", binary, ".")
	output, err := build.CombinedOutput()
	require.NoError(t, err, string(output))

	dir := t.TempDir()
	workflows := filepath.Join(dir, ".github", "workflows")
	require.NoError(t, os.MkdirAll(workflows, 0700))
	require.NoError(t, os.Mkdir(filepath.Join(dir, ".git"), 0700))
	workflow := []byte("on: push\njobs:\n  ci:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v4\n")
	require.NoError(t, os.WriteFile(filepath.Join(workflows, "ci.yml"), workflow, 0600))
	run := func(code int, args ...string) (string, string) {
		t.Helper()
		cmd := exec.Command(binary, append([]string{"actions-lock"}, args...)...)
		cmd.Dir = workflows
		cmd.Env = []string{"HOME=" + dir, "GH_CONFIG_DIR=" + dir, "NO_COLOR=1", "GH_NO_UPDATE_NOTIFIER=1"}
		var stdout, stderr bytes.Buffer
		cmd.Stdout, cmd.Stderr = &stdout, &stderr
		err := cmd.Run()
		if code == 0 {
			require.NoError(t, err, stderr.String())
		} else {
			var exit *exec.ExitError
			require.ErrorAs(t, err, &exit)
			require.Equal(t, code, exit.ExitCode(), stderr.String())
		}
		return stdout.String(), stderr.String()
	}

	out, diagnostic := run(0, "--help")
	require.Contains(t, out, "--verify-local ")
	require.NotContains(t, out, "[=true|false]")
	require.Empty(t, diagnostic)

	out, diagnostic = run(1, "--verify-local", "--json=valid,findings", "ci.yml")
	require.Empty(t, diagnostic)
	var report struct {
		Valid    *bool             `json:"valid"`
		Findings []json.RawMessage `json:"findings"`
	}
	require.NoError(t, json.Unmarshal([]byte(out), &report))
	require.NotNil(t, report.Valid)
	require.False(t, *report.Valid)
	require.NotEmpty(t, report.Findings)
	require.Contains(t, out, "actions/checkout@v4")
	_, err = os.Stat(filepath.Join(workflows, "actions.lock"))
	require.ErrorIs(t, err, os.ErrNotExist)

	out, diagnostic = run(2, "--no-fix=invalid")
	require.Empty(t, out)
	require.Contains(t, diagnostic, "strconv.ParseBool")

	out, diagnostic = run(2, "--invalid")
	require.Empty(t, out)
	require.Equal(t, "unknown flag: --invalid\n", diagnostic)
}
