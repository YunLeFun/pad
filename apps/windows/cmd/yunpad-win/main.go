package main

import (
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"syscall"

	"fun.yunle.pad/winhost/internal/host"
	"fun.yunle.pad/winhost/internal/mdns"
	"fun.yunle.pad/winhost/internal/protocol"
	"fun.yunle.pad/winhost/internal/trust"
	"fun.yunle.pad/winhost/internal/winos"
)

func main() {
	defaultHost, _ := os.Hostname()
	if defaultHost == "" {
		defaultHost = "YunPad-Windows"
	}

	hostName := flag.String("name", defaultHost, "显示在手机端的电脑名称")
	portFlag := flag.Int("port", 0, "监听 TCP 端口（0 表示自动分配）")
	console := flag.Bool("console", false, "以命令行模式运行（不启动系统托盘）")
	flag.Parse()

	trustPath, err := trust.DefaultPath()
	if err != nil {
		log.Fatalf("无法定位配置目录: %v", err)
	}
	store, err := trust.Open(trustPath)
	if err != nil {
		log.Fatalf("无法打开信任设备存储: %v", err)
	}

	driver := winos.NewDriver()
	srv := host.NewServer(*hostName, driver, store)
	listenPort := *portFlag
	var port uint16
	if listenPort == 0 {
		if saved := store.SavedPort(); saved > 0 {
			if p, bindErr := srv.Listen(fmt.Sprintf(":%d", saved)); bindErr == nil {
				port = p
			}
		}
	}
	if port == 0 {
		port, err = srv.Listen(fmt.Sprintf(":%d", listenPort))
		if err != nil {
			log.Fatalf("TCP 监听失败: %v", err)
		}
	}
	if *portFlag == 0 {
		if saveErr := store.SavePort(port); saveErr != nil {
			log.Printf("保存默认端口失败: %v", saveErr)
		}
	}
	defer srv.Close()

	responder, err := mdns.Start(protocol.BonjourTCPType, *hostName, defaultHost, port)
	if err != nil {
		log.Printf("mDNS 广播启动失败（仍可在手机端手动输入 IP:%d 直连）: %v", port, err)
	} else {
		defer responder.Stop()
	}

	log.Printf("云板 Windows 宿主已启动：%s (端口 %d, IPs=%v)", *hostName, port, mdns.ActiveLANIPv4Strings())

	if *console {
		sig := make(chan os.Signal, 1)
		signal.Notify(sig, syscall.SIGINT, syscall.SIGTERM)
		<-sig
		return
	}

	winos.RunTray(*hostName, port, winos.TrayCallbacks{
		ListTrusted:      store.List,
		ConnectedDevices: srv.ConnectedDevices,
		RevokeDevice: func(clientID string) error {
			if err := store.Remove(clientID); err != nil {
				return err
			}
			srv.DisconnectClient(clientID)
			return nil
		},
		ClearAllTrust: func() error {
			if err := store.Clear(); err != nil {
				return err
			}
			srv.DisconnectAll()
			return nil
		},
	})
}
