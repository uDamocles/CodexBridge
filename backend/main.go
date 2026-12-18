package main

import (
	"context"
	"errors"
	"log"
	"os"
	"os/signal"
	"syscall"
)

func main() {
	if handled, err := platformCommand(os.Args[1:]); handled {
		if err != nil {
			log.Fatal(err)
		}
		return
	}
	if len(os.Args) > 1 {
		switch os.Args[1] {
		case "doctor":
			if err := runDoctor(os.Args[2:], os.Stdout); err != nil {
				log.Fatal(err)
			}
			return
		case "broker":
			if err := runBroker(); err != nil {
				log.Fatalf("broker: %v", err)
			}
			return
		case "phone":
			if err := runPhoneCommand(os.Args[2:]); err != nil {
				log.Fatalf("phone: %v", err)
			}
			return
		case "dashboard":
			if err := runDashboard(os.Args[2:]); err != nil {
				log.Fatalf("dashboard: %v", err)
			}
			return
		case "notify-eilik":
			if err := runEilikNotificationCommand(os.Args[2:], os.Stdout); err != nil {
				log.Printf("Eilik notification: %v", err)
			}
			return
		case "hook":
			if len(os.Args) < 3 {
				log.Fatal("hook: expected 'silent' or 'console'")
			}
			var err error
			switch os.Args[2] {
			case "silent":
				err = runSilentHookCommand(os.Args[3:], os.Stdin, os.Stdout)
			case "console":
				err = runConsoleHookCommand(os.Args[3:], os.Stdin, os.Stdout)
			default:
				log.Fatal("hook: expected 'silent' or 'console'")
			}
			if err != nil {
				log.Fatalf("hook: %v", err)
			}
			return
		case "configure-codex":
			if err := validateHookControlAddress(envOr("CODEX_BRIDGE_CONTROL_ADDR", defaultControlAddress)); err != nil {
				log.Fatal(err)
			}
			executable, err := os.Executable()
			if err != nil {
				log.Fatalf("configure Codex: %v", err)
			}
			if err := installCodexSilentIntegration(
				os.Getenv("CODEX_HOME"),
				executable,
				sleepSettingsPath(),
			); err != nil {
				log.Fatalf("configure Codex: %v", err)
			}
			return
		}
	}
	cfg, err := loadConfig()
	if err != nil {
		log.Fatalf("configuration: %v", err)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	h := newHub(cfg)
	var p *proxy
	client, err := newBrokerClient(cfg.Token, h)
	if err != nil {
		log.Printf("mobile broker disabled; Codex remains connected: %v", err)
	}
	p = newProxy(h, func(directory string) {
		projectConfig, loadErr := loadDetectedProjectConfig(directory)
		if loadErr != nil {
			log.Printf("mobile bridge disabled for this session: %v", loadErr)
			return
		}
		h.configureProject(projectConfig)
		if client != nil {
			if registerErr := client.register(projectConfig); registerErr != nil {
				log.Printf("register conversation with mobile broker: %v", registerErr)
			}
		}
	})
	if client != nil {
		p.onServerMessage = client.observe
		if err := client.start(ctx, p); err != nil {
			log.Printf("mobile broker disabled; Codex remains connected: %v", err)
		}
		if usesExplicitProjectConfig() {
			h.configureProject(cfg)
			if err := client.register(cfg); err != nil {
				log.Printf("register static conversation with mobile broker: %v", err)
			}
		}
	}
	log.Printf("Codex mobile bridge waiting for IntelliJ project context")

	proxyErrors := make(chan error, 1)
	go func() {
		proxyErrors <- p.run(ctx, cfg.RealCodexBinary, os.Args[1:])
	}()

	select {
	case err := <-proxyErrors:
		if err != nil && !errors.Is(err, context.Canceled) {
			log.Printf("proxy stopped: %v", err)
		}
		stop()
	case <-ctx.Done():
	}
}
