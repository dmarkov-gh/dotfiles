// Package dotfiles is a patrol local feature that runs scripts/audit.nu of a dotfiles repo and shows its open findings.
package dotfiles

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"sync"
	"time"

	"go.yaml.in/yaml/v3"

	"patrol/sdk"
	"patrol/sdk/proc"
)

const (
	name      = "dotfiles"
	jobAudit  = name + "/audit"
	jobStatus = name + "/status"
	script    = "scripts/audit.nu"
	keyReport = name + "_report" // ui/index.tsx reads it

	auditTimeout  = 30 * time.Minute
	statusEvery   = 5 * time.Minute
	statusTimeout = 30 * time.Second
)

var errDir = errors.New("dotfiles: option dir holds no " + script)

//nolint:gochecknoinits // a local feature registers its factory from its init
func init() { sdk.RegisterLocal(name, factory) }

type (
	finding struct {
		ID       string `json:"id"`
		Area     string `json:"area"`
		Severity string `json:"severity"`
		Title    string `json:"title"`
		File     string `json:"file"`
		Evidence string `json:"evidence"`
		Source   string `json:"source"`
		Action   string `json:"action"`
	}

	// report is the output of `audit.nu status --json`; Rerun, the command of an audit at once, is the feature's own.
	report struct {
		Rerun     string     `json:"rerun"`
		Fix       string     `json:"fix"`
		CheckedAt *time.Time `json:"checked_at"`
		Stale     bool       `json:"stale"`
		Error     string     `json:"error"`
		Unchecked []string   `json:"unchecked"`
		Findings  []finding  `json:"findings"`
	}

	audit struct {
		dir  string
		push func()

		mu   sync.Mutex
		last *report
	}
)

func factory(opts *yaml.Node, host sdk.Host) (*sdk.Feature, error) {
	var o struct {
		Dir string `yaml:"dir"`
	}

	if err := opts.Decode(&o); err != nil {
		return nil, fmt.Errorf("%s: options: %w", name, err)
	}

	dir, err := expand(o.Dir)
	if err != nil {
		return nil, err
	}

	// Push without keys never rebuilds the sidebar.
	a := &audit{dir: dir, push: func() { host.Push(); sdk.PushPins(host) }}

	return &sdk.Feature{
		Entry: sdk.Entry{
			What: "Daily read-only audit of the dotfiles", Icon: "FileDiff",
			Needs: []string{"os", "net"}, Jobs: []string{jobAudit, jobStatus},
		},
		Module: sdk.Module{
			Jobs: []sdk.Job{
				{ID: jobAudit, Class: sdk.JobClassNetwork, Label: "Dotfiles audit",
					Does: []string{"asks audit.nu whether an audit is due", "runs a read-only Claude over what changed"}, Run: a.audit},
				{ID: jobStatus, Class: sdk.JobClassLocal, Label: "Dotfiles findings",
					Does: []string{"reads the last audit", "drops the findings you decided on"}, Run: a.status},
			},
			Sections: []sdk.BoardSection{
				sdk.PageSection(name, a.rows), // shown when ui/ did not build
				{
					Key: keyReport, Routes: []string{"patrol"}, View: (*report)(nil),
					Build: func(context.Context) (any, error) { return a.snapshot(), nil },
				},
			},
			Pins: []sdk.Pin{{Name: "open-findings", Sizes: []string{"1x1", "2x1"}, Build: a.pin}},
		},
		// audit.nu audits once a day; the hourly call catches up after sleep.
		Paces: map[string]sdk.Pace{
			jobAudit:  {Every: time.Hour, Timeout: auditTimeout},
			jobStatus: {Every: statusEvery, Timeout: statusTimeout},
		},
	}, nil
}

// expand is dir with a leading ~ made the home dir; a dir without the audit script is an error.
func expand(dir string) (string, error) {
	if dir == "~" || strings.HasPrefix(dir, "~/") {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", fmt.Errorf("%s: %w", name, err)
		}

		dir = filepath.Join(home, dir[1:])
	}

	if !filepath.IsAbs(dir) {
		return "", fmt.Errorf("%w: %q is no absolute path", errDir, dir)
	}

	if _, err := os.Stat(filepath.Join(dir, script)); err != nil {
		return "", fmt.Errorf("%w: %w", errDir, err)
	}

	return dir, nil
}

func (a *audit) nu(ctx context.Context, args ...string) ([]byte, error) {
	out, err := proc.OutputEnv(ctx, nil, "nu", append([]string{filepath.Join(a.dir, script)}, args...)...)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", name, err)
	}

	return out, nil
}

// audit leaves a failed run in the report too, so the findings are read either way.
func (a *audit) audit(ctx context.Context) error {
	_, err := a.nu(ctx, "run")

	return errors.Join(err, a.status(ctx))
}

func (a *audit) status(ctx context.Context) error {
	out, err := a.nu(ctx, "status", "--json")
	if err != nil {
		return err
	}

	r := new(report)
	if err = json.Unmarshal(out, r); err != nil {
		return fmt.Errorf("%s: parse status: %w", name, err)
	}

	r.Rerun = "nu " + strconv.Quote(filepath.Join(a.dir, script)) + " run --force"

	a.mu.Lock()
	same := reflect.DeepEqual(a.last, r)
	a.last = r
	a.mu.Unlock()

	if !same {
		a.push()
	}

	return nil
}

func (a *audit) snapshot() *report {
	a.mu.Lock()
	defer a.mu.Unlock()

	return a.last
}

// rows never say "clean" over an audit that failed, skipped a source or is overdue.
func (a *audit) rows(context.Context) []sdk.PageRow {
	r := a.snapshot()
	if r == nil {
		return nil
	}

	var rows []sdk.PageRow

	if r.Error != "" {
		rows = append(rows, sdk.PageRow{Tone: sdk.ToneFail, Text: "The last audit failed", Detail: r.Error})
	}

	checked := "never"
	if r.CheckedAt != nil {
		checked = r.CheckedAt.Format(time.DateTime)
	}

	if r.Stale {
		rows = append(rows, sdk.PageRow{Tone: sdk.ToneFail, Text: "The audit is overdue", Detail: "last checked: " + checked})
	}

	for _, u := range r.Unchecked {
		rows = append(rows, sdk.PageRow{Tone: sdk.ToneFail, Text: "Not checked: " + u})
	}

	if len(r.Findings) > 0 {
		rows = append(rows, sdk.PageRow{Tone: sdk.ToneYou, Text: r.Fix, Detail: "Run it in a terminal: patrol never edits the dotfiles"})
	}

	for i := range r.Findings {
		rows = append(rows, r.Findings[i].row())
	}

	if len(rows) == 0 {
		return []sdk.PageRow{{Tone: sdk.ToneDone, Text: "No open findings", Detail: "last checked: " + checked}}
	}

	return rows
}

func (f *finding) tone() string {
	if f.Severity == "high" {
		return sdk.ToneFail
	}

	return sdk.ToneYou
}

func (f *finding) row() sdk.PageRow {
	link := ""
	if strings.HasPrefix(f.Source, "https://") {
		link = f.Source
	}

	return sdk.PageRow{
		Tone: f.tone(), Text: f.Severity + ": " + f.Title, Link: link,
		Detail: f.Action + " · " + f.File,
	}
}

// pin never returns an error for a failed audit: patrol would report the pin itself as broken.
func (a *audit) pin(context.Context, string) (sdk.PinBody, error) {
	r := a.snapshot()
	if r == nil {
		const unread = "not read yet"

		return pinBody(sdk.ToneIdle, unread, sdk.PinText(unread)), nil
	}

	body := r.face()

	if r.Error != "" {
		body.Parts = append(body.Parts, sdk.PinText(r.Error).InPeek())
	}

	for _, u := range r.Unchecked {
		body.Parts = append(body.Parts, sdk.PinText("not checked: "+u).InPeek())
	}

	if r.CheckedAt != nil {
		body.Parts = append(body.Parts, sdk.PinLine(sdk.PinSpan{Text: "checked ", Age: r.CheckedAt.Unix()}).InPeek())
	}

	return body, nil
}

// face puts the state first: the sidebar row takes only the first part.
func (r *report) face() sdk.PinBody {
	n := len(r.Findings)
	open := plural(n, "open finding", "open findings")

	tone := sdk.ToneYou
	for i := range r.Findings {
		if r.Findings[i].tone() == sdk.ToneFail {
			tone = sdk.ToneFail
		}
	}

	failed := ""

	switch {
	case r.Error != "":
		failed = "audit failed"
	case r.Stale:
		failed = "audit overdue"
	}

	switch {
	case failed != "" && n > 0:
		return pinBody(sdk.ToneFail, failed+", "+strconv.Itoa(n)+" "+open, sdk.PinFail(failed), sdk.PinCount(n, tone, open))
	case failed != "":
		return pinBody(sdk.ToneFail, failed, sdk.PinFail(failed))
	case n > 0:
		return pinBody(tone, open, sdk.PinCount(n, tone, open))
	case len(r.Unchecked) > 0:
		skipped := strconv.Itoa(len(r.Unchecked)) + " " + plural(len(r.Unchecked), "source", "sources") + " not checked"

		return pinBody(sdk.ToneIdle, skipped, sdk.PinText(skipped))
	}

	return pinBody(sdk.ToneDone, "", sdk.PinDone("no open findings"))
}

func pinBody(tone, sub string, parts ...sdk.PinPart) sdk.PinBody {
	return sdk.PinBody{Tone: tone, Parts: parts, Sidebar: &sdk.PinSidebar{Text: name, Sub: sub}}
}

func plural(n int, one, many string) string {
	if n == 1 {
		return one
	}

	return many
}
