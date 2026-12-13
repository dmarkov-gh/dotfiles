package dotfiles

import (
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"

	"go.yaml.in/yaml/v3"

	"patrol/sdk"
)

// stubHost is a Host that keeps the keys of each push; any other method panics.
type stubHost struct {
	sdk.Host

	pushes *[][]string
}

func (h stubHost) Push(keys ...string) { *h.pushes = append(*h.pushes, keys) }

// build is the feature over a temp repo whose audit script is body.
func build(t *testing.T, body string) (f *sdk.Feature, pushes *[][]string) {
	t.Helper()

	if _, err := exec.LookPath("nu"); err != nil {
		t.Skip("nu is not on PATH")
	}

	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "scripts"), 0o700); err != nil {
		t.Fatal(err)
	}

	if err := os.WriteFile(filepath.Join(dir, script), []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}

	var node yaml.Node
	if err := node.Encode(map[string]any{"dir": dir}); err != nil {
		t.Fatal(err)
	}

	pushes = new([][]string)

	f, err := factory(&node, stubHost{pushes: pushes})
	if err != nil {
		t.Fatal(err)
	}

	return f, pushes
}

func statusScript(report string) string {
	return "def 'main run' [] { exit 1 }\ndef 'main status' [--json] { print r#'" + report + "'# }\ndef main [] {}\n"
}

// pinOf is the body of the feature's pin.
func pinOf(t *testing.T, f *sdk.Feature) sdk.PinBody {
	t.Helper()

	body, err := f.Module.Pins[0].Build(t.Context(), name)
	if err != nil {
		t.Fatal(err)
	}

	return body
}

// checkEntry compares the pin's sidebar row with the tone, the mark (nil for none) and the Sub.
func checkEntry(t *testing.T, body *sdk.PinBody, tone string, mark *sdk.Mark, sub string) {
	t.Helper()

	want := sdk.PinEntry{Tone: tone, Text: name, Sub: sub, Mark: mark}
	if got, ok := body.Entry(name); !ok || !reflect.DeepEqual(got, want) {
		t.Errorf("sidebar entry = %+v with mark %+v, want %+v with mark %+v", got, got.Mark, want, mark)
	}
}

// peek is the text of the parts kept off the face.
func peek(body *sdk.PinBody) []string {
	var out []string

	for i := range body.Parts {
		if body.Parts[i].Peek {
			out = append(out, body.Parts[i].Spans[0].Text)
		}
	}

	return out
}

func TestStatusRows(t *testing.T) {
	t.Parallel()

	const (
		at  = `"checked_at":"2026-12-13T10:00:00+02:00"`
		two = `"findings":[{"id":"a","severity":"low"},{"id":"b","severity":"medium"}]`
	)

	done, fail := sdk.DoneMark(0), sdk.FailMark(0)
	oneHigh, twoYou := sdk.CountMark(1, sdk.ToneFail), sdk.CountMark(2, sdk.ToneYou)

	for name, tc := range map[string]struct {
		report, tone, text string

		pinTone string
		mark    *sdk.Mark
		sub     string
		peek    []string
	}{
		"clean": {
			`{` + at + `,"stale":false,"error":null,"unchecked":[],"findings":[]}`, sdk.ToneDone, "No open findings",
			sdk.ToneDone, &done, "", []string{"checked "},
		},
		"never": {
			`{"checked_at":null,"stale":true,"error":null,"unchecked":[],"findings":[]}`, sdk.ToneFail, "The audit is overdue",
			sdk.ToneFail, &fail, "audit overdue", nil,
		},
		"failed": {
			`{` + at + `,"error":"limit","unchecked":[],"findings":[]}`, sdk.ToneFail, "The last audit failed",
			sdk.ToneFail, &fail, "audit failed", []string{"limit", "checked "},
		},
		"unchecked": {
			`{` + at + `,"unchecked":["packages: down"],"findings":[]}`, sdk.ToneFail, "Not checked: packages: down",
			sdk.ToneIdle, nil, "1 source not checked", []string{"not checked: packages: down", "checked "},
		},
		"finding": {
			`{"fix":"claude x",` + at + `,"findings":[{"id":"a","severity":"high","title":"T","source":"https://x.y"}]}`,
			sdk.ToneYou, "claude x",
			sdk.ToneFail, &oneHigh, "open finding", []string{"checked "},
		},
		"findings": {
			`{"fix":"claude x",` + at + `,"unchecked":["packages: down"],` + two + `}`, sdk.ToneFail, "Not checked: packages: down",
			sdk.ToneYou, &twoYou, "open findings", []string{"not checked: packages: down", "checked "},
		},
		"failed with findings": {
			`{` + at + `,"error":"limit",` + two + `}`, sdk.ToneFail, "The last audit failed",
			sdk.ToneFail, &fail, "audit failed, 2 open findings", []string{"limit", "checked "},
		},
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()

			f, pushes := build(t, statusScript(tc.report))

			for range 2 {
				if err := f.Module.Jobs[1].Run(t.Context()); err != nil {
					t.Fatal(err)
				}
			}

			if len(*pushes) != 2 || !slices.Contains(slices.Concat(*pushes...), sdk.KeyPins) {
				t.Errorf("pushes = %q, want the page and the pins once for an unchanged report", *pushes)
			}

			got, err := f.Module.Sections[0].Build(t.Context())
			if err != nil {
				t.Fatal(err)
			}

			rows, ok := got.([]sdk.PageRow)
			if !ok || len(rows) == 0 || rows[0].Tone != tc.tone || rows[0].Text != tc.text {
				t.Fatalf("rows = %+v, want first a %s row %q", got, tc.tone, tc.text)
			}

			if last := rows[len(rows)-1]; name == "finding" && (last.Text != "high: T" || last.Link != "https://x.y") {
				t.Errorf("last row = %+v, want the finding with its link", last)
			}

			body := pinOf(t, f)
			checkEntry(t, &body, tc.pinTone, tc.mark, tc.sub)

			if got := peek(&body); !slices.Equal(got, tc.peek) {
				t.Errorf("peek = %q, want %q", got, tc.peek)
			}
		})
	}
}

func TestOverdueAuditKeepsTheFindings(t *testing.T) {
	t.Parallel()

	f, _ := build(t, statusScript(`{"stale":true,"findings":[{"id":"a","severity":"low"}]}`))
	if err := f.Module.Jobs[1].Run(t.Context()); err != nil {
		t.Fatal(err)
	}

	body, fail := pinOf(t, f), sdk.FailMark(0)
	checkEntry(t, &body, sdk.ToneFail, &fail, "audit overdue, 1 open finding")

	if len(body.Parts) != 2 || body.Parts[1].Mark != sdk.CountMark(1, sdk.ToneYou) || body.Parts[1].Peek {
		t.Errorf("parts = %+v, want the open finding second", body.Parts)
	}
}

func TestPinBeforeTheFirstReport(t *testing.T) {
	t.Parallel()

	f, _ := build(t, statusScript(`{}`))
	body := pinOf(t, f)

	checkEntry(t, &body, sdk.ToneIdle, nil, "not read yet")

	if len(body.Parts) != 1 {
		t.Errorf("parts = %+v, want the text alone", body.Parts)
	}
}

func TestFailedAuditStillReadsTheReport(t *testing.T) {
	t.Parallel()

	f, _ := build(t, statusScript(`{"error":"limit","findings":[]}`))

	if err := f.Module.Jobs[0].Run(t.Context()); err == nil {
		t.Error("run: want the audit's error")
	}

	body, fail := pinOf(t, f), sdk.FailMark(0)
	checkEntry(t, &body, sdk.ToneFail, &fail, "audit failed")
}

func TestExpandRefusesADirWithoutTheScript(t *testing.T) {
	t.Parallel()

	for _, dir := range []string{"", "relative", t.TempDir()} {
		if got, err := expand(dir); err == nil {
			t.Errorf("expand(%q) = %q, want an error", dir, got)
		}
	}
}

func TestReportSection(t *testing.T) {
	t.Parallel()

	f, _ := build(t, statusScript(`{"findings":[{"id":"a","area":"docs","action":"do it"}]}`))
	if err := f.Module.Jobs[1].Run(t.Context()); err != nil {
		t.Fatal(err)
	}

	sec := f.Module.Sections[1]

	got, err := sec.Build(t.Context())
	if err != nil {
		t.Fatal(err)
	}

	r, ok := got.(*report)
	if !ok || sec.Key != keyReport || len(r.Findings) != 1 || r.Findings[0].Action != "do it" || !strings.HasSuffix(r.Rerun, " run --force") {
		t.Errorf("section %s = %+v, want the report with its finding and rerun command", sec.Key, got)
	}
}
