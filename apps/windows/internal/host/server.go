package host

import (
	"crypto/rand"
	"encoding/json"
	"fmt"
	"image"
	"log"
	"net"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	padcrypto "fun.yunle.pad/winhost/internal/crypto"
	"fun.yunle.pad/winhost/internal/protocol"
	"fun.yunle.pad/winhost/internal/trust"
)

type Server struct {
	HostName string
	Driver   OSDriver
	Trust    *trust.Store

	ln           net.Listener
	mu           sync.Mutex
	pasteMu      sync.Mutex
	sessions     map[string]*session
	pendingConns map[net.Conn]struct{}
	closed       bool
	closedCh     chan struct{}
	closeOnce    sync.Once
	wg           sync.WaitGroup
}

func NewServer(hostName string, driver OSDriver, store *trust.Store) *Server {
	return &Server{
		HostName:     hostName,
		Driver:       driver,
		Trust:        store,
		sessions:     make(map[string]*session),
		pendingConns: make(map[net.Conn]struct{}),
		closedCh:     make(chan struct{}),
	}
}

func (s *Server) isClosed() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.closed
}

func (s *Server) Listen(addr string) (uint16, error) {
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		return 0, err
	}
	s.ln = ln
	port := uint16(ln.Addr().(*net.TCPAddr).Port)
	s.wg.Add(1)
	go s.acceptLoop()
	return port, nil
}

func (s *Server) Close() {
	s.closeOnce.Do(func() {
		close(s.closedCh)
	})
	s.mu.Lock()
	s.closed = true
	ln := s.ln
	pending := make([]net.Conn, 0, len(s.pendingConns))
	for c := range s.pendingConns {
		pending = append(pending, c)
		delete(s.pendingConns, c)
	}
	active := make([]*session, 0, len(s.sessions))
	for id, sess := range s.sessions {
		active = append(active, sess)
		delete(s.sessions, id)
	}
	s.mu.Unlock()

	if ln != nil {
		_ = ln.Close()
	}
	for _, c := range pending {
		_ = c.Close()
	}
	for _, sess := range active {
		sess.close()
	}
	s.wg.Wait()
}

func (s *Server) DisconnectAll() {
	s.mu.Lock()
	toClose := make([]*session, 0, len(s.sessions))
	for id, sess := range s.sessions {
		toClose = append(toClose, sess)
		delete(s.sessions, id)
	}
	s.mu.Unlock()
	for _, sess := range toClose {
		sess.close()
	}
}

func (s *Server) DisconnectClient(clientID string) {
	s.mu.Lock()
	cur := s.sessions[clientID]
	if cur != nil {
		delete(s.sessions, clientID)
	}
	s.mu.Unlock()
	if cur != nil {
		cur.close()
	}
}

func (s *Server) ConnectedDevices() []string {
	s.mu.Lock()
	names := make([]string, 0, len(s.sessions))
	for _, sess := range s.sessions {
		name := sess.clientName
		if name == "" {
			name = sess.clientID
		}
		names = append(names, name)
	}
	s.mu.Unlock()
	sort.Strings(names)
	return names
}

func (s *Server) acceptLoop() {
	defer s.wg.Done()
	for {
		conn, err := s.ln.Accept()
		if err != nil {
			s.mu.Lock()
			done := s.closed
			s.mu.Unlock()
			if done {
				return
			}
			continue
		}
		if tc, ok := conn.(*net.TCPConn); ok {
			_ = tc.SetNoDelay(true)
		}
		s.wg.Add(1)
		go func(c net.Conn) {
			defer s.wg.Done()
			s.handleConn(c)
		}(conn)
	}
}

type fileTransfer struct {
	id        string
	name      string
	target    string
	total     int
	buf       []byte
	offset    int
	startedAt time.Time
}

type heldKeyID struct {
	macKey uint16
	mods   uint8
	proc   string
}

type session struct {
	server      *Server
	conn        net.Conn
	writeMu     sync.Mutex
	channel     *padcrypto.ControlChannel
	motionMu    sync.Mutex
	motion      protocol.MotionSnapshot
	earlyMotion *protocol.MotionSnapshot
	udpMu       sync.Mutex
	udpConn     *net.UDPConn
	udpClosed   bool
	appMu       sync.RWMutex
	app         AppInfo
	clientID    string
	clientName  string
	captureMu   sync.Mutex
	captureID   string
	captureImg  image.Image
	captureAt   time.Time
	transferMu  sync.Mutex
	transfer    *fileTransfer
	heldMu      sync.Mutex
	heldButtons map[string]*time.Timer
	heldKeys    map[heldKeyID]struct{}
	closeOnce   sync.Once
	closedCh    chan struct{}
}

func newSession(s *Server, conn net.Conn) *session {
	return &session{
		server:      s,
		conn:        conn,
		heldButtons: make(map[string]*time.Timer),
		heldKeys:    make(map[heldKeyID]struct{}),
		closedCh:    make(chan struct{}),
	}
}

func (sess *session) getApp() AppInfo {
	sess.appMu.RLock()
	defer sess.appMu.RUnlock()
	return sess.app
}

func (sess *session) setApp(app AppInfo) {
	sess.appMu.Lock()
	sess.app = app
	sess.appMu.Unlock()
}

func (sess *session) verifyTargetApp(target string) bool {
	if strings.TrimSpace(target) == "" {
		return true
	}
	cur := sess.server.Driver.ForegroundApp()
	return strings.EqualFold(cur.BundleID, target)
}

func (sess *session) releaseMouseButton(button string) {
	sess.heldMu.Lock()
	timer, held := sess.heldButtons[button]
	if held {
		timer.Stop()
		delete(sess.heldButtons, button)
	}
	sess.heldMu.Unlock()
	if held {
		sess.server.Driver.MouseButton(button, false)
	}
}

func (sess *session) releaseAllHeldInputs() {
	sess.heldMu.Lock()
	buttons := make([]string, 0, len(sess.heldButtons))
	for btn, timer := range sess.heldButtons {
		timer.Stop()
		buttons = append(buttons, btn)
		delete(sess.heldButtons, btn)
	}
	keys := make([]heldKeyID, 0, len(sess.heldKeys))
	for k := range sess.heldKeys {
		keys = append(keys, k)
		delete(sess.heldKeys, k)
	}
	sess.heldMu.Unlock()
	for _, btn := range buttons {
		sess.server.Driver.MouseButton(btn, false)
	}
	for _, k := range keys {
		sess.server.Driver.KeyState(k.macKey, k.mods, false, k.proc)
	}
}

func (sess *session) send(name string, body any) error {
	payload, err := protocol.EncodePayload(name, body)
	if err != nil {
		return err
	}
	return sess.writeRawPayload(payload)
}

func (sess *session) sendSingle(name string, value any) error {
	payload, err := protocol.EncodeSingleArgPayload(name, value)
	if err != nil {
		return err
	}
	return sess.writeRawPayload(payload)
}

func (sess *session) writeRawPayload(payload []byte) error {
	// Hold writeMu across SealFrame and Write so frame counter order matches wire order.
	sess.writeMu.Lock()
	defer sess.writeMu.Unlock()
	var frame []byte
	var err error
	if sess.channel != nil {
		frame, err = sess.channel.SealFrame(payload)
		if err != nil {
			return err
		}
	} else {
		frame = protocol.WrapFrame(payload)
	}
	_, err = sess.conn.Write(frame)
	return err
}

func (sess *session) close() {
	sess.closeOnce.Do(func() {
		close(sess.closedCh)
		sess.releaseAllHeldInputs()
		sess.udpMu.Lock()
		sess.udpClosed = true
		uc := sess.udpConn
		sess.udpConn = nil
		sess.udpMu.Unlock()
		if uc != nil {
			_ = uc.Close()
		}
		sess.captureMu.Lock()
		sess.captureID = ""
		sess.captureImg = nil
		sess.captureMu.Unlock()
		sess.transferMu.Lock()
		sess.transfer = nil
		sess.transferMu.Unlock()
		_ = sess.conn.Close()
	})
}

func (s *Server) handleConn(conn net.Conn) {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		_ = conn.Close()
		return
	}
	s.pendingConns[conn] = struct{}{}
	s.mu.Unlock()

	sess := newSession(s, conn)
	defer func() {
		s.mu.Lock()
		delete(s.pendingConns, conn)
		if sess.clientID != "" && s.sessions[sess.clientID] == sess {
			delete(s.sessions, sess.clientID)
		}
		s.mu.Unlock()
		sess.close()
	}()

	// Bound handshake reads so stalled unauthenticated peers cannot block shutdown.
	_ = conn.SetReadDeadline(time.Now().Add(15 * time.Second))

	// Step 1: Read plaintext .hello
	raw, err := protocol.ReadFrame(conn, protocol.MaxFrameSize)
	if err != nil {
		return
	}
	cmd, err := protocol.DecodePayload(raw)
	if err != nil || cmd.Name != "hello" {
		return
	}
	var hello protocol.HelloPayload
	if err := json.Unmarshal(cmd.Body, &hello); err != nil {
		return
	}
	if hello.ProtocolVersion != protocol.ProtocolVersion {
		_ = sess.send("helloAck", protocol.HelloAckPayload{
			Accepted:        false,
			Status:          "protocolMismatch",
			HostName:        s.HostName,
			ProtocolVersion: protocol.ProtocolVersion,
			Reason:          fmt.Sprintf("协议版本不匹配（宿主 v%d）", protocol.ProtocolVersion),
		})
		return
	}

	// Step 2: Optional V2 Ed25519 + X25519 + ChaCha20-Poly1305 handshake
	hasV2 := len(hello.IdentityPublicKey) == 32 && len(hello.EphemeralPublicKey) == 32
	if !hasV2 {
		if existing, ok := s.Trust.Get(hello.ClientID); ok && len(existing.PublicKey) > 0 {
			_ = sess.send("helloAck", protocol.HelloAckPayload{
				Accepted:        false,
				Status:          "rejected",
				HostName:        s.HostName,
				ProtocolVersion: protocol.ProtocolVersion,
				Reason:          "拒绝明文降级连接",
			})
			return
		}
	} else {
		hs, err := padcrypto.NewControlHandshake()
		if err != nil {
			return
		}
		challenge, err := padcrypto.RandomChallenge()
		if err != nil {
			return
		}
		if err := sess.send("helloAck", protocol.HelloAckPayload{
			Accepted:           false,
			Status:             "challengeRequired",
			HostName:           s.HostName,
			ProtocolVersion:    protocol.ProtocolVersion,
			EphemeralPublicKey: hs.PublicKey(),
			Challenge:          challenge,
		}); err != nil {
			return
		}
		ch, err := hs.DeriveChannel(hello.EphemeralPublicKey, challenge, true)
		if err != nil {
			return
		}
		sess.channel = ch

		proofSealed, err := protocol.ReadFrame(conn, protocol.MaxFrameSize+padcrypto.ControlOverheadBytes)
		if err != nil {
			return
		}
		proofPlain, err := ch.OpenPayload(proofSealed)
		if err != nil {
			return
		}
		proofCmd, err := protocol.DecodePayload(proofPlain)
		if err != nil || proofCmd.Name != "authProof" {
			return
		}
		var proof protocol.AuthProofPayload
		if err := json.Unmarshal(proofCmd.Body, &proof); err != nil {
			return
		}
		transcript := padcrypto.AuthTranscript(hello.ClientID, hello.EphemeralPublicKey, hs.PublicKey(), challenge)
		if !padcrypto.VerifyIdentitySignature(hello.IdentityPublicKey, transcript, proof.Signature) {
			_ = sess.send("helloAck", protocol.HelloAckPayload{
				Accepted:        false,
				Status:          "rejected",
				HostName:        s.HostName,
				ProtocolVersion: protocol.ProtocolVersion,
				Reason:          "设备签名验证失败",
			})
			return
		}
	}

	// Step 3: Trust check / manual pairing approval (never kick an active authorized session).
	trusted, mismatch := s.Trust.IsTrustedMatch(hello.ClientID, hello.IdentityPublicKey)
	if mismatch {
		_ = sess.send("helloAck", protocol.HelloAckPayload{
			Accepted:        false,
			Status:          "rejected",
			HostName:        s.HostName,
			ProtocolVersion: protocol.ProtocolVersion,
			Reason:          "设备公钥已变化，请在电脑端清除已信任设备后重连",
		})
		return
	}
	newlyPaired := false
	if !trusted {
		_ = conn.SetReadDeadline(time.Time{})
		code := protocol.ShortDeviceCode(hello.ClientID)
		_ = sess.send("helloAck", protocol.HelloAckPayload{
			Accepted:        false,
			Status:          "pendingApproval",
			HostName:        s.HostName,
			ProtocolVersion: protocol.ProtocolVersion,
			Reason:          "请在 Windows 电脑上确认配对码 " + code,
		})
		resCh := make(chan bool, 1)
		go func() {
			resCh <- s.Driver.ConfirmPairing(hello.ClientName, code)
		}()
		var approved bool
		select {
		case approved = <-resCh:
		case <-s.closedCh:
			return
		case <-time.After(60 * time.Second):
			_ = sess.send("helloAck", protocol.HelloAckPayload{
				Accepted:        false,
				Status:          "rejected",
				HostName:        s.HostName,
				ProtocolVersion: protocol.ProtocolVersion,
				Reason:          "配对确认已超时",
			})
			return
		}
		if s.isClosed() {
			return
		}
		if !approved {
			_ = sess.send("helloAck", protocol.HelloAckPayload{
				Accepted:        false,
				Status:          "rejected",
				HostName:        s.HostName,
				ProtocolVersion: protocol.ProtocolVersion,
				Reason:          "电脑端拒绝了连接",
			})
			return
		}
		if err := s.Trust.Trust(hello.ClientID, hello.ClientName, hello.IdentityPublicKey); err != nil {
			log.Printf("trust save failed: %v", err)
			return
		}
		newlyPaired = true
	} else if hasV2 {
		// Pin verified Ed25519 identity when upgrading a legacy unpinned pairing.
		if existing, ok := s.Trust.Get(hello.ClientID); ok && len(existing.PublicKey) == 0 {
			if err := s.Trust.Trust(hello.ClientID, hello.ClientName, hello.IdentityPublicKey); err != nil {
				log.Printf("legacy identity pin failed: %v", err)
			}
		}
	}
	_ = conn.SetReadDeadline(time.Time{})

	// Promote session atomically while rechecking trust so a concurrent revocation
	// cannot leave a pending handshake promoted as authorized.
	sess.clientID = hello.ClientID
	sess.clientName = hello.ClientName
	s.mu.Lock()
	delete(s.pendingConns, conn)
	trustedNow, mismatchNow := s.Trust.IsTrustedMatch(hello.ClientID, hello.IdentityPublicKey)
	if s.closed || !trustedNow || mismatchNow {
		s.mu.Unlock()
		return
	}
	old := s.sessions[hello.ClientID]
	s.sessions[hello.ClientID] = sess
	s.mu.Unlock()
	if old != nil {
		old.close()
	}

	if err := sess.send("helloAck", protocol.HelloAckPayload{
		Accepted:        true,
		Status:          "authorized",
		HostName:        s.HostName,
		ProtocolVersion: protocol.ProtocolVersion,
		HostID:          s.Trust.HostID(),
	}); err != nil {
		if newlyPaired {
			_ = s.Trust.Remove(hello.ClientID)
		}
		return
	}

	sess.setApp(s.Driver.ForegroundApp())
	sess.sendHostState()

	if hello.MotionV1 != nil && *hello.MotionV1 {
		sess.startMotionUDP()
	}

	// Foreground app watcher
	go sess.watchForegroundApp()

	// Main receive loop
	for {
		maxLen := protocol.MaxFrameSize
		if sess.channel != nil {
			maxLen += padcrypto.ControlOverheadBytes
		}
		frame, err := protocol.ReadFrame(conn, maxLen)
		if err != nil {
			return
		}
		plain := frame
		if sess.channel != nil {
			plain, err = sess.channel.OpenPayload(frame)
			if err != nil {
				return
			}
		}
		c, err := protocol.DecodePayload(plain)
		if err != nil {
			return
		}
		sess.handleCommand(c)
	}
}

func (sess *session) sendHostState() {
	app := sess.getApp()
	_ = sess.send("hostState", protocol.HostStatePayload{
		HostName:         sess.server.HostName,
		AppName:          app.Name,
		BundleIdentifier: app.BundleID,
		IconPNG:          app.IconPNG,
		ExtendedKeys:     protocol.BoolPtr(true),
		MediaKeys:        protocol.BoolPtr(true),
		ImagePaste:       protocol.BoolPtr(true),
		ScreenCapture:    protocol.BoolPtr(true),
		LiveView:         protocol.BoolPtr(false),
		BracketKeys:      protocol.BoolPtr(true),
		AppSwitcher:      protocol.BoolPtr(true),
		FilePaste:        protocol.BoolPtr(true),
		WakeDisplay:      protocol.BoolPtr(true),
		SleepControl:     protocol.BoolPtr(true),
	})
}

func (sess *session) watchForegroundApp() {
	ticker := time.NewTicker(800 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-sess.closedCh:
			return
		case <-ticker.C:
			cur := sess.server.Driver.ForegroundApp()
			prev := sess.getApp()
			if cur.Name != prev.Name || cur.BundleID != prev.BundleID || (len(prev.IconPNG) == 0 && len(cur.IconPNG) > 0) {
				sess.setApp(cur)
				sess.sendHostState()
			}
		}
	}
}

func (sess *session) startMotionUDP() {
	key, err := padcrypto.NewMotionKey()
	if err != nil {
		return
	}
	udpAddr, err := net.ResolveUDPAddr("udp", ":0")
	if err != nil {
		return
	}
	udpConn, err := net.ListenUDP("udp", udpAddr)
	if err != nil {
		return
	}
	sess.udpMu.Lock()
	if sess.udpClosed {
		sess.udpMu.Unlock()
		_ = udpConn.Close()
		return
	}
	sess.udpConn = udpConn
	sess.udpMu.Unlock()

	port := uint16(udpConn.LocalAddr().(*net.UDPAddr).Port)
	wire := padcrypto.NewMotionWire(key)
	_ = sess.send("motionOffer", protocol.MotionOfferPayload{Port: port, Key: key})

	go func() {
		buf := make([]byte, 256)
		for {
			n, src, err := udpConn.ReadFromUDP(buf)
			if err != nil {
				return
			}
			snap, ok := wire.Decode(buf[:n])
			if !ok {
				continue
			}
			// Always echo verified datagrams so client RTT/jitter diagnostics work natively.
			_, _ = udpConn.WriteToUDP(wire.Encode(snap), src)
			if snap.Epoch == 0 {
				continue
			}
			sess.applyMotionSnapshot(snap)
		}
	}()
}

func (sess *session) applyMotionSnapshot(next protocol.MotionSnapshot) {
	sess.motionMu.Lock()
	defer sess.motionMu.Unlock()
	if next.Epoch > sess.motion.Epoch {
		// Buffer latest sample for a future epoch whose TCP motionStart has not arrived yet.
		if sess.earlyMotion == nil || next.Epoch > sess.earlyMotion.Epoch ||
			(next.Epoch == sess.earlyMotion.Epoch && next.Sequence >= sess.earlyMotion.Sequence) {
			cp := next
			sess.earlyMotion = &cp
		}
		return
	}
	dx, dy, sx, sy, ok := sess.motion.Consume(next)
	if !ok {
		return
	}
	if dx != 0 || dy != 0 {
		sess.server.Driver.MoveMouse(dx, dy)
	}
	if sx != 0 || sy != 0 {
		sess.server.Driver.Scroll(sx, sy)
	}
}

func (sess *session) handleCommand(cmd protocol.RawCommand) {
	d := sess.server.Driver
	switch cmd.Name {
	case "ping":
		var p protocol.PingPongPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			_ = sess.send("pong", p)
		}
	case "motionStart":
		var p protocol.MotionStartPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			sess.motionMu.Lock()
			if p.Epoch >= sess.motion.Epoch {
				sess.motion = protocol.MotionSnapshot{Epoch: p.Epoch}
				if sess.earlyMotion != nil && sess.earlyMotion.Epoch == p.Epoch {
					early := *sess.earlyMotion
					sess.earlyMotion = nil
					if dx, dy, sx, sy, ok := sess.motion.Consume(early); ok {
						if dx != 0 || dy != 0 {
							d.MoveMouse(dx, dy)
						}
						if sx != 0 || sy != 0 {
							d.Scroll(sx, sy)
						}
					}
				}
			}
			sess.motionMu.Unlock()
		}
	case "motionSync":
		var snap protocol.MotionSnapshot
		if protocol.DecodeSingleArg(cmd.Body, &snap) == nil {
			sess.applyMotionSnapshot(snap)
		}
	case "pointerDelta":
		var p protocol.PointerDeltaPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			d.MoveMouse(p.DX, p.DY)
		}
	case "scrollDelta":
		var p protocol.ScrollDeltaPayload
		if json.Unmarshal(cmd.Body, &p) == nil && p.Phase == "changed" {
			d.Scroll(p.DX, p.DY)
		}
	case "mouseClick":
		var p protocol.MouseClickPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			d.MouseClick(p.Button)
		}
	case "mouseButton":
		var p protocol.MouseButtonPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			if p.IsDown {
				sess.heldMu.Lock()
				existing := sess.heldButtons[p.Button]
				if existing != nil {
					existing.Reset(3 * time.Second)
					sess.heldMu.Unlock()
				} else {
					btn := p.Button
					sess.heldButtons[btn] = time.AfterFunc(3*time.Second, func() {
						sess.releaseMouseButton(btn)
					})
					sess.heldMu.Unlock()
					d.MouseButton(btn, true)
				}
			} else {
				sess.releaseMouseButton(p.Button)
			}
		}
	case "keyTap":
		var p protocol.KeyTapPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			d.KeyTap(p.KeyCode, p.Modifiers, sess.getApp().ProcessName)
		}
	case "keyState":
		var p protocol.KeyStatePayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			proc := sess.getApp().ProcessName
			id := heldKeyID{macKey: p.KeyCode, mods: p.Modifiers, proc: proc}
			sess.heldMu.Lock()
			if p.IsDown {
				sess.heldKeys[id] = struct{}{}
			} else {
				delete(sess.heldKeys, id)
			}
			sess.heldMu.Unlock()
			d.KeyState(p.KeyCode, p.Modifiers, p.IsDown, proc)
		}
	case "modifierTap":
		var p protocol.ModifierTapPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			d.ModifierTap(p.KeyCode)
		}
	case "mediaKey":
		var key string
		if protocol.DecodeSingleArg(cmd.Body, &key) == nil {
			d.MediaKey(key)
		}
	case "sleepDisplay":
		d.SleepDisplay()
	case "wakeDisplay":
		d.WakeDisplay()
	case "sleepMac":
		d.SleepMachine()
	case "pasteText":
		var p protocol.PasteTextPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			sess.server.pasteMu.Lock()
			ok, msg := d.PasteText(p.Text, p.PressReturnAfter)
			sess.server.pasteMu.Unlock()
			_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: ok, Message: msg})
		}
	case "pasteImage":
		var p protocol.PasteImagePayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			if len(p.Data) == 0 || len(p.Data) > protocol.MaxImageBytes {
				_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: "图片大小超出限制"})
				return
			}
			sess.server.pasteMu.Lock()
			if !sess.verifyTargetApp(p.TargetBundleID) {
				sess.server.pasteMu.Unlock()
				_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: "前台应用已切换，已取消粘贴"})
				return
			}
			ok, msg := d.PasteImage(p.Data)
			sess.server.pasteMu.Unlock()
			_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: ok, Message: msg})
		}
	case "pasteFile":
		var p protocol.PasteFilePayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			sess.handleFileChunk(p)
		}
	case "runningAppsRequest":
		var p protocol.RunningAppsRequestPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			apps := d.RunningApps()
			if apps == nil {
				apps = []protocol.RunningApp{}
			}
			_ = sess.send("runningAppsResponse", protocol.RunningAppsResponsePayload{
				RequestID: p.RequestID,
				Apps:      apps,
			})
		}
	case "activateApp":
		var p protocol.ActivateAppPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			d.ActivateApp(p.BundleIdentifier)
		}
	case "screenCaptureRequest":
		var p protocol.ScreenCaptureRequestPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			sess.handleCaptureRequest(p)
		}
	case "screenCaptureCommit":
		var p protocol.ScreenCaptureCommitPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			sess.handleCaptureCommit(p)
		}
	case "screenCaptureCancel":
		var p protocol.ScreenCaptureCancelPayload
		if json.Unmarshal(cmd.Body, &p) == nil {
			sess.captureMu.Lock()
			if sess.captureID == p.CaptureID {
				sess.captureID = ""
				sess.captureImg = nil
			}
			sess.captureMu.Unlock()
		}
	}
}

func (sess *session) handleFileChunk(p protocol.PasteFilePayload) {
	c := p.Chunk
	if !protocol.ValidFileName(c.Name) || c.Total <= 0 || c.Total > protocol.MaxFileBytes || c.Offset < 0 || c.Offset+len(c.Data) > c.Total {
		sess.transferMu.Lock()
		if sess.transfer != nil && sess.transfer.id == c.TransferID {
			sess.transfer = nil
		}
		sess.transferMu.Unlock()
		_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: "无效文件分片"})
		return
	}

	sess.transferMu.Lock()
	if sess.transfer != nil && time.Since(sess.transfer.startedAt) > 30*time.Second {
		sess.transfer = nil
	}
	tr := sess.transfer
	if tr == nil || tr.id != c.TransferID {
		if c.Offset != 0 {
			sess.transferMu.Unlock()
			_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: "文件传输偏移错误"})
			return
		}
		tr = &fileTransfer{
			id:        c.TransferID,
			name:      c.Name,
			target:    c.Target,
			total:     c.Total,
			buf:       make([]byte, c.Total),
			startedAt: time.Now(),
		}
		sess.transfer = tr
	}
	if c.Total != tr.total || c.Name != tr.name || c.Target != tr.target ||
		c.Offset != tr.offset || tr.offset+len(c.Data) > len(tr.buf) {
		sess.transfer = nil
		sess.transferMu.Unlock()
		_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: "文件分片元数据不一致或乱序"})
		return
	}
	copy(tr.buf[tr.offset:], c.Data)
	tr.offset += len(c.Data)
	done := tr.offset == tr.total
	var fileData []byte
	var fileName string
	if done {
		fileData = tr.buf
		fileName = tr.name
		sess.transfer = nil
	}
	sess.transferMu.Unlock()

	if !done {
		_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: true})
		return
	}

	baseDir := filepath.Join(os.TempDir(), "yunpad-win-files")
	if err := os.MkdirAll(baseDir, 0o700); err != nil {
		_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: err.Error()})
		return
	}
	subDir, err := os.MkdirTemp(baseDir, "yp-*")
	if err != nil {
		_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: err.Error()})
		return
	}
	path := filepath.Join(subDir, fileName)
	if err := os.WriteFile(path, fileData, 0o600); err != nil {
		_ = os.RemoveAll(subDir)
		_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: err.Error()})
		return
	}

	sess.server.pasteMu.Lock()
	if !sess.verifyTargetApp(c.Target) {
		sess.server.pasteMu.Unlock()
		_ = os.RemoveAll(subDir)
		_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: false, Message: "前台应用已切换，已取消粘贴"})
		return
	}
	ok, msg := sess.server.Driver.PasteFile(path)
	sess.server.pasteMu.Unlock()
	if !ok {
		_ = os.RemoveAll(subDir)
	} else {
		time.AfterFunc(2*time.Minute, func() { _ = os.RemoveAll(subDir) })
	}
	_ = sess.send("pasteResult", protocol.PasteResultPayload{RequestID: p.RequestID, OK: ok, Message: msg})
}

func (sess *session) handleCaptureRequest(p protocol.ScreenCaptureRequestPayload) {
	var displayID uint32
	if p.DisplayID != nil {
		displayID = *p.DisplayID
	}
	img, displays, windows, err := sess.server.Driver.CaptureScreen(displayID)
	if err != nil {
		_ = sess.send("screenCaptureError", protocol.ScreenCaptureErrorPayload{
			RequestID: p.RequestID,
			Reason:    "captureFailed",
			Message:   err.Error(),
		})
		return
	}
	preview := downscaleIfNeeded(img, 1600)
	jpegBytes, err := encodeJPEGMaxBytes(preview, protocol.MaxPreviewBytes)
	if err != nil {
		_ = sess.send("screenCaptureError", protocol.ScreenCaptureErrorPayload{
			RequestID: p.RequestID,
			Reason:    "captureFailed",
			Message:   err.Error(),
		})
		return
	}
	captureID := randomHex(8)
	sess.captureMu.Lock()
	sess.captureID = captureID
	sess.captureImg = img
	sess.captureAt = time.Now()
	sess.captureMu.Unlock()
	if displays == nil {
		displays = []protocol.CaptureDisplay{}
	}
	if windows == nil {
		windows = []protocol.CaptureWindow{}
	}
	b := img.Bounds()
	_ = sess.send("screenCaptureFrame", protocol.ScreenCaptureFramePayload{
		RequestID:   p.RequestID,
		CaptureID:   captureID,
		DisplayID:   displayID,
		Displays:    displays,
		PixelWidth:  b.Dx(),
		PixelHeight: b.Dy(),
		Windows:     windows,
		PreviewJPEG: jpegBytes,
	})
}

func (sess *session) handleCaptureCommit(p protocol.ScreenCaptureCommitPayload) {
	sess.captureMu.Lock()
	var img image.Image
	if sess.captureID == p.CaptureID && sess.captureImg != nil && time.Since(sess.captureAt) <= 2*time.Minute {
		img = sess.captureImg
	}
	sess.captureMu.Unlock()
	if img == nil {
		_ = sess.send("screenCaptureCommitResult", protocol.ScreenCaptureCommitResultPayload{
			RequestID: p.RequestID,
			OK:        false,
			Message:   "截图会话已过期",
		})
		return
	}

	processedImg, pngBytes, err := cropAndAnnotatePNG(img, p.CropRect, p.Annotations)
	if err != nil {
		_ = sess.send("screenCaptureCommitResult", protocol.ScreenCaptureCommitResultPayload{
			RequestID: p.RequestID,
			OK:        false,
			Message:   err.Error(),
		})
		return
	}

	clearCapture := func() {
		sess.captureMu.Lock()
		if sess.captureID == p.CaptureID {
			sess.captureID = ""
			sess.captureImg = nil
		}
		sess.captureMu.Unlock()
	}

	switch p.Action {
	case "copyToClipboard":
		sess.server.pasteMu.Lock()
		ok, msg := sess.server.Driver.CopyImage(pngBytes)
		sess.server.pasteMu.Unlock()
		if ok {
			clearCapture()
		}
		_ = sess.send("screenCaptureCommitResult", protocol.ScreenCaptureCommitResultPayload{
			RequestID: p.RequestID, OK: ok, Message: msg,
		})
	case "pasteToFrontmostApp":
		sess.server.pasteMu.Lock()
		if !sess.verifyTargetApp(p.TargetBundleID) {
			sess.server.pasteMu.Unlock()
			_ = sess.send("screenCaptureCommitResult", protocol.ScreenCaptureCommitResultPayload{
				RequestID: p.RequestID, OK: false, Message: "前台应用已切换，已取消粘贴",
			})
			return
		}
		ok, msg := sess.server.Driver.PasteImage(pngBytes)
		sess.server.pasteMu.Unlock()
		if ok {
			clearCapture()
		}
		_ = sess.send("screenCaptureCommitResult", protocol.ScreenCaptureCommitResultPayload{
			RequestID: p.RequestID, OK: ok, Message: msg,
		})
	case "exportToClient":
		exported, err := encodeJPEGMaxBytes(downscaleIfNeeded(processedImg, 1600), protocol.MaxExportBytes)
		if err != nil {
			_ = sess.send("screenCaptureCommitResult", protocol.ScreenCaptureCommitResultPayload{
				RequestID: p.RequestID, OK: false, Message: err.Error(),
			})
			return
		}
		_ = sess.send("screenCaptureCommitResult", protocol.ScreenCaptureCommitResultPayload{
			RequestID: p.RequestID, OK: true, ExportedImage: exported,
		})
	default:
		_ = sess.send("screenCaptureCommitResult", protocol.ScreenCaptureCommitResultPayload{
			RequestID: p.RequestID, OK: false, Message: "Windows 端暂不支持 OCR，请使用复制/粘贴/分享",
		})
	}
}

func randomHex(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return fmt.Sprintf("%x", b)
}
