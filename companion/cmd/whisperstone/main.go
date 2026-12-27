//go:build windows

// Command whisperstone puts WoW Forever's chat on a paired phone. It runs on the gaming
// PC, reads the add-on's coloured blocks off the screen and answers through files the
// game loads. It never presses a key and never touches the game's memory.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"runtime/debug"
	"strings"
	"time"

	"github.com/stevenpetroff/steamdeckforever/companion/internal/bridge"
	"github.com/stevenpetroff/steamdeckforever/companion/internal/hub"
	"github.com/stevenpetroff/steamdeckforever/companion/internal/letters"
	"github.com/stevenpetroff/steamdeckforever/companion/internal/pairing"
	"github.com/stevenpetroff/steamdeckforever/companion/internal/protocol"
	"github.com/stevenpetroff/steamdeckforever/companion/internal/server"
)

const usage = `whisperstone - WoW Forever chat on your phone

  whisperstone install ADDON-FOLDER   put the add-on into the game (game closed)
  whisperstone uninstall              take it out again (game closed)
  whisperstone run                    the program the phone talks to
  whisperstone unpair                 sign every phone out; /reload, then /ws pair

Settings are in %LOCALAPPDATA%\Whisperstone\config.json:
  addons  the game's Interface\AddOns folder
  listen  where to answer, always on this PC itself (default 127.0.0.1:7480)
  url     the address the phone uses, for the pairing code
`

type config struct {
	AddOns string `json:"addons"`
	Listen string `json:"listen"`
	URL    string `json:"url"`
}

func (c config) secretPath(dir string) string { return filepath.Join(dir, "secret") }

func load(dir string) (config, error) {
	c := config{AddOns: `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns`, Listen: "127.0.0.1:7480"}
	b, err := os.ReadFile(filepath.Join(dir, "config.json"))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return c, err
	}
	if err == nil {
		if err := json.Unmarshal([]byte(strings.TrimPrefix(string(b), "\ufeff")), &c); err != nil {
			return c, fmt.Errorf("config.json: %w", err)
		}
	}
	host, _, err := net.SplitHostPort(c.Listen)
	if ip := net.ParseIP(host); err != nil || ip == nil || !ip.IsLoopback() {
		return c, errors.New("config.json: listen must be an address on this PC itself, like 127.0.0.1:7480")
	}
	if c.URL == "" {
		c.URL = "http://" + c.Listen
	}
	return c, nil
}

func main() {
	if err := command(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "whisperstone:", err)
		os.Exit(1)
	}
}

func command(args []string) error {
	// Tests keep their data, and a make-believe game, in a folder of their own.
	dir, test := os.Getenv("WHISPERSTONE_TEST"), true
	if dir == "" {
		dir, test = filepath.Join(os.Getenv("LOCALAPPDATA"), "Whisperstone"), false
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	cfg, err := load(dir)
	if err != nil {
		return err
	}
	var game bridge.Game = &screen{}
	if test {
		game = &pretend{dir: dir}
	}
	box := letters.Box{AddOns: cfg.AddOns}
	what := ""
	if len(args) > 0 {
		what = args[0]
	}
	if (what == "install" || what == "uninstall") && game.Session() != "" {
		return errors.New("quit World of Warcraft first")
	}
	switch {
	case what == "install" && len(args) == 2:
		if _, err := os.Stat(filepath.Join(args[1], "Whisperstone.toc")); err != nil {
			return errors.New("that isn't the add-on's folder")
		}
		if err := box.Install(os.DirFS(args[1])); err != nil {
			return err
		}
		return pair(cfg, dir)
	case what == "uninstall":
		return box.Uninstall()
	case what == "unpair":
		if _, err := pairing.Reset(cfg.secretPath(dir)); err != nil {
			return err
		}
		return pair(cfg, dir)
	case what == "run":
		out := os.Stderr
		if !test {
			if out, err = logFile(dir); err != nil {
				return err
			}
			defer out.Close()
		}
		log := slog.New(slog.NewTextHandler(out, nil))
		if err := run(cfg, dir, box, game, log); err != nil {
			log.Error("stopped", "err", err)
			return err
		}
		return nil
	}
	fmt.Print(usage)
	return nil
}

// pair writes the pairing code where the add-on can show it (/ws pair).
func pair(cfg config, dir string) error {
	secret, err := pairing.LoadOrCreate(cfg.secretPath(dir))
	if err != nil {
		return err
	}
	return pairing.WriteLua(filepath.Join(cfg.AddOns, "Whisperstone"), strings.TrimSuffix(cfg.URL, "/")+"/#"+secret.Hex())
}

// logFile is where "run" writes, since it has no window. It keeps the run before as well.
func logFile(dir string) (*os.File, error) {
	path := filepath.Join(dir, "whisperstone.log")
	if err := os.Rename(path, path+".old"); err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err // another copy is running and has it open
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return nil, err
	}
	return f, debug.SetCrashOutput(f, debug.CrashOptions{})
}

func run(cfg config, dir string, box letters.Box, game bridge.Game, log *slog.Logger) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	if !box.Installed() {
		return errors.New("the add-on isn't installed")
	}
	// First, so that a second copy stops here and never touches the bells.
	ln, err := net.Listen("tcp", cfg.Listen)
	if err != nil {
		return err
	}
	if err := pair(cfg, dir); err != nil {
		return err
	}
	u, err := url.Parse(cfg.URL)
	if err != nil {
		return err
	}

	h := hub.New(500)
	armed := filepath.Join(dir, "armed")
	was, _ := os.ReadFile(armed)
	b := bridge.New(bridge.Options{Game: game, Box: box, Log: log, Armed: string(was),
		Publish: func(m protocol.Message) { h.Publish(m) },
		SetArmed: func(session string) {
			if err := os.WriteFile(armed, []byte(session), 0o600); err != nil {
				log.Error("remembering the game", "err", err)
			}
		}})
	secrets := &secretFile{path: cfg.secretPath(dir)}
	srv := server.New(server.Options{Feed: feed{h}, Actor: b, Status: b, Secret: secrets,
		Static: server.WebFS(), Hosts: []string{u.Host}, Logger: log})
	go func() {
		for old := secrets.Current().Hex(); ; time.Sleep(2 * time.Second) {
			if now := secrets.Current(); now.Valid() && now.Hex() != old {
				old = now.Hex()
				srv.DisconnectAll()
			}
		}
	}()

	web := &http.Server{Handler: srv.Handler(), ReadHeaderTimeout: 10 * time.Second,
		BaseContext: func(net.Listener) context.Context { return ctx }}
	go func() {
		<-ctx.Done()
		web.Close()
	}()
	go b.Run(ctx)
	log.Info("ready", "listen", cfg.Listen)
	if err := web.Serve(ln); !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

type feed struct{ h *hub.Hub }

func (f feed) Snapshot() []protocol.Message { return f.h.Snapshot() }
func (f feed) Subscribe() ([]protocol.Message, <-chan server.FeedEvent, func()) {
	history, sub := f.h.Subscribe(256)
	return history, sub.C(), sub.Close
}

// secretFile reads the secret each time, so "unpair" from another window takes effect.
type secretFile struct{ path string }

func (f *secretFile) Current() pairing.Secret {
	s, err := pairing.LoadOrCreate(f.path)
	if err != nil {
		return pairing.Secret{} // not valid: nobody gets in
	}
	return s
}
