package host

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"image"
	"image/jpeg"
	"image/png"
	"net"
	"path/filepath"
	"sync"
	"testing"
	"time"

	padcrypto "fun.yunle.pad/winhost/internal/crypto"
	"fun.yunle.pad/winhost/internal/protocol"
	"fun.yunle.pad/winhost/internal/trust"
)

type fakeDriver struct {
	mu           sync.Mutex
	approve      bool
	dx, dy       float64
	clicks       []string
	mouseEvents  []string
	lastText     string
	lastRet      bool
	copiedImages int
	pastedImages int
	fgBundleID   string
}

func (f *fakeDriver) MoveMouse(dx, dy float64) {
	f.mu.Lock()
	f.dx += dx
	f.dy += dy
	f.mu.Unlock()
}
func (f *fakeDriver) Scroll(_, _ float64) {}
func (f *fakeDriver) MouseClick(button string) {
	f.mu.Lock()
	f.clicks = append(f.clicks, button)
	f.mu.Unlock()
}
func (f *fakeDriver) MouseButton(button string, isDown bool) {
	f.mu.Lock()
	state := "up"
	if isDown {
		state = "down"
	}
	f.mouseEvents = append(f.mouseEvents, button+":"+state)
	f.mu.Unlock()
}
func (f *fakeDriver) KeyTap(_ uint16, _ uint8, _ string)           {}
func (f *fakeDriver) KeyState(_ uint16, _ uint8, _ bool, _ string) {}
func (f *fakeDriver) ModifierTap(_ uint16)                         {}
func (f *fakeDriver) MediaKey(_ string)                            {}
func (f *fakeDriver) LockScreen()                                  {}
func (f *fakeDriver) SleepDisplay()                                {}
func (f *fakeDriver) WakeDisplay()                                 {}
func (f *fakeDriver) SleepMachine()                                {}
func (f *fakeDriver) PasteText(text string, ret bool) (bool, string) {
	f.mu.Lock()
	f.lastText = text
	f.lastRet = ret
	f.mu.Unlock()
	return true, ""
}
func (f *fakeDriver) CopyImage(_ []byte) (bool, string) {
	f.mu.Lock()
	f.copiedImages++
	f.mu.Unlock()
	return true, ""
}
func (f *fakeDriver) PasteImage(_ []byte) (bool, string) {
	f.mu.Lock()
	f.pastedImages++
	f.mu.Unlock()
	return true, ""
}
func (f *fakeDriver) PasteFile(_ string) (bool, string) { return true, "" }
var testIconPNG = func() []byte {
	var buf bytes.Buffer
	_ = png.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 4, 4)))
	return buf.Bytes()
}()

func (f *fakeDriver) ForegroundApp() AppInfo {
	f.mu.Lock()
	bid := f.fgBundleID
	f.mu.Unlock()
	if bid == "" {
		bid = "win:code.exe"
	}
	return AppInfo{Name: "Code", BundleID: bid, ProcessName: "code.exe", IconPNG: testIconPNG}
}
func (f *fakeDriver) RunningApps() []protocol.RunningApp { return nil }
func (f *fakeDriver) ActivateApp(_ string)               {}
func (f *fakeDriver) CaptureScreen(_ uint32) (image.Image, []protocol.CaptureDisplay, []protocol.CaptureWindow, error) {
	return image.NewRGBA(image.Rect(0, 0, 100, 100)), nil, nil, nil
}
func (f *fakeDriver) ConfirmPairing(_, _ string) bool { return f.approve }

func TestFullV2HandshakeMotionAndPaste(t *testing.T) {
	store, err := trust.Open(filepath.Join(t.TempDir(), "trusted.json"))
	if err != nil {
		t.Fatal(err)
	}
	drv := &fakeDriver{approve: true}
	srv := NewServer("TestPC", drv, store)
	port, err := srv.Listen("127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()

	conn, err := net.DialTimeout("tcp", net.JoinHostPort("127.0.0.1", itoa(port)), 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()

	idPub, idPriv, _ := ed25519.GenerateKey(rand.Reader)
	hs, _ := padcrypto.NewControlHandshake()
	clientID := "AB12CD34-5678-90EF-1234-567890ABCDEF"
	motion := true

	frame, _ := protocol.EncodeFrame("hello", protocol.HelloPayload{
		ClientID:           clientID,
		ClientName:         "Pixel 9",
		ProtocolVersion:    protocol.ProtocolVersion,
		MotionV1:           &motion,
		IdentityPublicKey:  idPub,
		EphemeralPublicKey: hs.PublicKey(),
	})
	if _, err := conn.Write(frame); err != nil {
		t.Fatal(err)
	}

	// Read challengeRequired
	raw, err := protocol.ReadFrame(conn, protocol.MaxFrameSize)
	if err != nil {
		t.Fatal(err)
	}
	cmd, _ := protocol.DecodePayload(raw)
	var ack protocol.HelloAckPayload
	_ = json.Unmarshal(cmd.Body, &ack)
	if ack.Status != "challengeRequired" {
		t.Fatalf("expected challengeRequired, got %s", ack.Status)
	}

	ch, err := hs.DeriveChannel(ack.EphemeralPublicKey, ack.Challenge, false)
	if err != nil {
		t.Fatal(err)
	}
	transcript := padcrypto.AuthTranscript(clientID, hs.PublicKey(), ack.EphemeralPublicKey, ack.Challenge)
	sig := ed25519.Sign(idPriv, transcript)
	proofPlain, _ := protocol.EncodePayload("authProof", protocol.AuthProofPayload{Signature: sig})
	sealed, _ := ch.SealFrame(proofPlain)
	if _, err := conn.Write(sealed); err != nil {
		t.Fatal(err)
	}

	readEnc := func() protocol.RawCommand {
		t.Helper()
		f, err := protocol.ReadFrame(conn, protocol.MaxFrameSize+padcrypto.ControlOverheadBytes)
		if err != nil {
			t.Fatal(err)
		}
		pt, err := ch.OpenPayload(f)
		if err != nil {
			t.Fatal(err)
		}
		c, err := protocol.DecodePayload(pt)
		if err != nil {
			t.Fatal(err)
		}
		return c
	}

	if c := readEnc(); c.Name != "helloAck" {
		t.Fatalf("expected pendingApproval helloAck, got %s", c.Name)
	}
	if c := readEnc(); c.Name != "helloAck" {
		t.Fatalf("expected authorized helloAck, got %s", c.Name)
	}
	hsCmd := readEnc()
	if hsCmd.Name != "hostState" {
		t.Fatalf("expected hostState, got %s", hsCmd.Name)
	}
	var hsPayload protocol.HostStatePayload
	if err := json.Unmarshal(hsCmd.Body, &hsPayload); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(hsPayload.IconPNG, testIconPNG) {
		t.Fatalf("expected hostState iconPNG len=%d, got len=%d", len(testIconPNG), len(hsPayload.IconPNG))
	}
	offerCmd := readEnc()
	if offerCmd.Name != "motionOffer" {
		t.Fatalf("expected motionOffer, got %s", offerCmd.Name)
	}
	var offer protocol.MotionOfferPayload
	_ = json.Unmarshal(offerCmd.Body, &offer)

	// Verify UDP echo and motion delta
	udpConn, err := net.DialUDP("udp", nil, &net.UDPAddr{IP: net.ParseIP("127.0.0.1"), Port: int(offer.Port)})
	if err != nil {
		t.Fatal(err)
	}
	defer udpConn.Close()
	mw := padcrypto.NewMotionWire(offer.Key)

	msPlain, _ := protocol.EncodePayload("motionStart", protocol.MotionStartPayload{Epoch: 1})
	msSealed, _ := ch.SealFrame(msPlain)
	_, _ = conn.Write(msSealed)
	time.Sleep(30 * time.Millisecond)

	pkt := mw.Encode(protocol.MotionSnapshot{Epoch: 1, Sequence: 1, X: 25.0, Y: -10.0})
	_, _ = udpConn.Write(pkt)
	_ = udpConn.SetReadDeadline(time.Now().Add(time.Second))
	buf := make([]byte, 128)
	n, err := udpConn.Read(buf)
	if err != nil {
		t.Fatalf("udp echo failed: %v", err)
	}
	if _, ok := mw.Decode(buf[:n]); !ok {
		t.Fatal("invalid udp echo mac")
	}

	// Verify pasteText -> pasteResult ACK
	pastePlain, _ := protocol.EncodePayload("pasteText", protocol.PasteTextPayload{
		RequestID: "r-1", Text: "你好 Windows", PressReturnAfter: true,
	})
	pasteSealed, _ := ch.SealFrame(pastePlain)
	_, _ = conn.Write(pasteSealed)

	resCmd := readEnc()
	if resCmd.Name != "pasteResult" {
		t.Fatalf("expected pasteResult, got %s", resCmd.Name)
	}
	var res protocol.PasteResultPayload
	_ = json.Unmarshal(resCmd.Body, &res)
	if !res.OK || res.RequestID != "r-1" {
		t.Fatalf("unexpected pasteResult: %+v", res)
	}

	// Verify runningAppsResponse with empty list encodes "apps":[] (never null) for Swift JSONDecoder.
	appsPlain, _ := protocol.EncodePayload("runningAppsRequest", protocol.RunningAppsRequestPayload{RequestID: "apps-1"})
	appsSealed, _ := ch.SealFrame(appsPlain)
	_, _ = conn.Write(appsSealed)
	appsCmd := readEnc()
	if appsCmd.Name != "runningAppsResponse" {
		t.Fatalf("expected runningAppsResponse, got %s", appsCmd.Name)
	}
	var appsMap map[string]json.RawMessage
	_ = json.Unmarshal(appsCmd.Body, &appsMap)
	if string(appsMap["apps"]) != "[]" {
		t.Fatalf("expected non-null empty apps array [], got %s", string(appsMap["apps"]))
	}

	drv.mu.Lock()
	defer drv.mu.Unlock()
	if drv.dx != 25 || drv.dy != -10 {
		t.Fatalf("expected mouse (25,-10), got (%.1f, %.1f)", drv.dx, drv.dy)
	}
	if drv.lastText != "你好 Windows" || !drv.lastRet {
		t.Fatalf("unexpected paste: %q ret=%v", drv.lastText, drv.lastRet)
	}
}

func TestConcurrentMultiDeviceSessions(t *testing.T) {
	store, err := trust.Open(filepath.Join(t.TempDir(), "trusted.json"))
	if err != nil {
		t.Fatal(err)
	}
	drv := &fakeDriver{approve: true}
	srv := NewServer("TestPC", drv, store)
	port, err := srv.Listen("127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()

	type testClient struct {
		id   string
		name string
		conn net.Conn
		ch   *padcrypto.ControlChannel
	}

	connectClient := func(clientID, clientName string) *testClient {
		t.Helper()
		conn, err := net.DialTimeout("tcp", net.JoinHostPort("127.0.0.1", itoa(port)), 2*time.Second)
		if err != nil {
			t.Fatal(err)
		}
		idPub, idPriv, _ := ed25519.GenerateKey(rand.Reader)
		hs, _ := padcrypto.NewControlHandshake()
		motion := true
		frame, _ := protocol.EncodeFrame("hello", protocol.HelloPayload{
			ClientID:           clientID,
			ClientName:         clientName,
			ProtocolVersion:    protocol.ProtocolVersion,
			MotionV1:           &motion,
			IdentityPublicKey:  idPub,
			EphemeralPublicKey: hs.PublicKey(),
		})
		if _, err := conn.Write(frame); err != nil {
			t.Fatal(err)
		}
		raw, err := protocol.ReadFrame(conn, protocol.MaxFrameSize)
		if err != nil {
			t.Fatal(err)
		}
		cmd, _ := protocol.DecodePayload(raw)
		var ack protocol.HelloAckPayload
		_ = json.Unmarshal(cmd.Body, &ack)
		ch, err := hs.DeriveChannel(ack.EphemeralPublicKey, ack.Challenge, false)
		if err != nil {
			t.Fatal(err)
		}
		transcript := padcrypto.AuthTranscript(clientID, hs.PublicKey(), ack.EphemeralPublicKey, ack.Challenge)
		sig := ed25519.Sign(idPriv, transcript)
		proofPlain, _ := protocol.EncodePayload("authProof", protocol.AuthProofPayload{Signature: sig})
		sealed, _ := ch.SealFrame(proofPlain)
		if _, err := conn.Write(sealed); err != nil {
			t.Fatal(err)
		}
		readEnc := func() protocol.RawCommand {
			t.Helper()
			_ = conn.SetReadDeadline(time.Now().Add(2 * time.Second))
			f, err := protocol.ReadFrame(conn, protocol.MaxFrameSize+padcrypto.ControlOverheadBytes)
			if err != nil {
				t.Fatalf("%s read failed: %v", clientName, err)
			}
			pt, err := ch.OpenPayload(f)
			if err != nil {
				t.Fatal(err)
			}
			c, err := protocol.DecodePayload(pt)
			if err != nil {
				t.Fatal(err)
			}
			return c
		}
		if c := readEnc(); c.Name != "helloAck" {
			t.Fatalf("%s expected pendingApproval helloAck, got %s", clientName, c.Name)
		}
		if c := readEnc(); c.Name != "helloAck" {
			t.Fatalf("%s expected authorized helloAck, got %s", clientName, c.Name)
		}
		if c := readEnc(); c.Name != "hostState" {
			t.Fatalf("%s expected hostState, got %s", clientName, c.Name)
		}
		if c := readEnc(); c.Name != "motionOffer" {
			t.Fatalf("%s expected motionOffer, got %s", clientName, c.Name)
		}
		return &testClient{id: clientID, name: clientName, conn: conn, ch: ch}
	}

	cA := connectClient("AAAA1111-1111-1111-1111-111111111111", "iPhone")
	defer cA.conn.Close()
	cB := connectClient("BBBB2222-2222-2222-2222-222222222222", "Android")
	defer cB.conn.Close()

	// Both devices must remain connected simultaneously.
	connected := srv.ConnectedDevices()
	if len(connected) != 2 || connected[0] != "Android" || connected[1] != "iPhone" {
		t.Fatalf("expected [Android iPhone], got %v", connected)
	}

	// Send paste + mouse commands from both clients concurrently.
	sendPaste := func(tc *testClient, reqID, text string) {
		t.Helper()
		plain, _ := protocol.EncodePayload("pasteText", protocol.PasteTextPayload{
			RequestID: reqID, Text: text, PressReturnAfter: false,
		})
		sealed, _ := tc.ch.SealFrame(plain)
		if _, err := tc.conn.Write(sealed); err != nil {
			t.Fatalf("%s write paste failed: %v", tc.name, err)
		}
		_ = tc.conn.SetReadDeadline(time.Now().Add(2 * time.Second))
		f, err := protocol.ReadFrame(tc.conn, protocol.MaxFrameSize+padcrypto.ControlOverheadBytes)
		if err != nil {
			t.Fatalf("%s read pasteResult failed: %v", tc.name, err)
		}
		pt, _ := tc.ch.OpenPayload(f)
		c, _ := protocol.DecodePayload(pt)
		if c.Name != "pasteResult" {
			t.Fatalf("%s expected pasteResult, got %s", tc.name, c.Name)
		}
	}
	sendPaste(cA, "p-a", "from-ios")
	sendPaste(cB, "p-b", "from-android")

	// Disconnecting client A must leave client B active.
	srv.DisconnectClient(cA.id)
	time.Sleep(40 * time.Millisecond)
	remaining := srv.ConnectedDevices()
	if len(remaining) != 1 || remaining[0] != "Android" {
		t.Fatalf("expected only [Android] remaining, got %v", remaining)
	}
	sendPaste(cB, "p-b2", "still-alive")
}

func TestCaptureExportCopyAndTargetAndShutdown(t *testing.T) {
	store, err := trust.Open(filepath.Join(t.TempDir(), "trusted.json"))
	if err != nil {
		t.Fatal(err)
	}
	drv := &fakeDriver{approve: true}
	srv := NewServer("TestPC", drv, store)
	port, err := srv.Listen("127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}

	// Verify Close() does not hang on stalled pending handshake.
	stalled, err := net.DialTimeout("tcp", net.JoinHostPort("127.0.0.1", itoa(port)), 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer stalled.Close()

	// Connect an authorized client.
	conn, err := net.DialTimeout("tcp", net.JoinHostPort("127.0.0.1", itoa(port)), 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	idPub, idPriv, _ := ed25519.GenerateKey(rand.Reader)
	hs, _ := padcrypto.NewControlHandshake()
	clientID := "CCCC3333-3333-3333-3333-333333333333"
	motion := true
	frame, _ := protocol.EncodeFrame("hello", protocol.HelloPayload{
		ClientID:           clientID,
		ClientName:         "TestPhone",
		ProtocolVersion:    protocol.ProtocolVersion,
		MotionV1:           &motion,
		IdentityPublicKey:  idPub,
		EphemeralPublicKey: hs.PublicKey(),
	})
	_, _ = conn.Write(frame)
	raw, err := protocol.ReadFrame(conn, protocol.MaxFrameSize)
	if err != nil {
		t.Fatal(err)
	}
	cmd, _ := protocol.DecodePayload(raw)
	var ack protocol.HelloAckPayload
	_ = json.Unmarshal(cmd.Body, &ack)
	ch, _ := hs.DeriveChannel(ack.EphemeralPublicKey, ack.Challenge, false)
	transcript := padcrypto.AuthTranscript(clientID, hs.PublicKey(), ack.EphemeralPublicKey, ack.Challenge)
	proofPlain, _ := protocol.EncodePayload("authProof", protocol.AuthProofPayload{Signature: ed25519.Sign(idPriv, transcript)})
	sealed, _ := ch.SealFrame(proofPlain)
	_, _ = conn.Write(sealed)

	readEnc := func() protocol.RawCommand {
		t.Helper()
		_ = conn.SetReadDeadline(time.Now().Add(2 * time.Second))
		f, err := protocol.ReadFrame(conn, protocol.MaxFrameSize+padcrypto.ControlOverheadBytes)
		if err != nil {
			t.Fatal(err)
		}
		pt, err := ch.OpenPayload(f)
		if err != nil {
			t.Fatal(err)
		}
		c, err := protocol.DecodePayload(pt)
		if err != nil {
			t.Fatal(err)
		}
		return c
	}
	sendEnc := func(name string, body any) {
		t.Helper()
		pt, err := protocol.EncodePayload(name, body)
		if err != nil {
			t.Fatal(err)
		}
		f, err := ch.SealFrame(pt)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := conn.Write(f); err != nil {
			t.Fatal(err)
		}
	}

	readEnc() // pendingApproval
	readEnc() // authorized
	readEnc() // hostState
	readEnc() // motionOffer

	// Request capture, export cropped rect, verify dimensions are 50x50 (not 100x100) and session stays alive.
	sendEnc("screenCaptureRequest", protocol.ScreenCaptureRequestPayload{RequestID: "cap-1"})
	capFrameCmd := readEnc()
	if capFrameCmd.Name != "screenCaptureFrame" {
		t.Fatalf("expected screenCaptureFrame, got %s", capFrameCmd.Name)
	}
	var capFrame protocol.ScreenCaptureFramePayload
	_ = json.Unmarshal(capFrameCmd.Body, &capFrame)

	sendEnc("screenCaptureCommit", protocol.ScreenCaptureCommitPayload{
		RequestID: "exp-1",
		CaptureID: capFrame.CaptureID,
		CropRect:  protocol.NormalizedRect{X: 0.2, Y: 0.2, Width: 0.5, Height: 0.5},
		Action:    "exportToClient",
	})
	expCmd := readEnc()
	var expRes protocol.ScreenCaptureCommitResultPayload
	_ = json.Unmarshal(expCmd.Body, &expRes)
	if !expRes.OK {
		t.Fatalf("expected export OK, got %+v", expRes)
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(expRes.ExportedImage))
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Width != 50 || cfg.Height != 50 {
		t.Fatalf("expected cropped 50x50 export, got %dx%d", cfg.Width, cfg.Height)
	}

	// Copy on the same capture session must succeed and must NOT invoke PasteImage.
	sendEnc("screenCaptureCommit", protocol.ScreenCaptureCommitPayload{
		RequestID: "copy-1",
		CaptureID: capFrame.CaptureID,
		CropRect:  protocol.NormalizedRect{X: 0, Y: 0, Width: 1, Height: 1},
		Action:    "copyToClipboard",
	})
	copyResCmd := readEnc()
	var copyRes protocol.ScreenCaptureCommitResultPayload
	_ = json.Unmarshal(copyResCmd.Body, &copyRes)
	if !copyRes.OK {
		t.Fatalf("expected copy OK after export, got %+v", copyRes)
	}

	// Target mismatch must reject pasteImage.
	sendEnc("pasteImage", protocol.PasteImagePayload{
		RequestID:      "img-mismatch",
		Data:           []byte{1, 2, 3},
		TargetBundleID: "win:other.exe",
	})
	mismatchCmd := readEnc()
	var mismatchRes protocol.PasteResultPayload
	_ = json.Unmarshal(mismatchCmd.Body, &mismatchRes)
	if mismatchRes.OK {
		t.Fatalf("expected target mismatch failure, got %+v", mismatchRes)
	}

	// Mouse down without matching up must be released when session closes.
	sendEnc("mouseButton", protocol.MouseButtonPayload{Button: "left", IsDown: true})
	time.Sleep(40 * time.Millisecond)

	done := make(chan struct{})
	go func() {
		srv.Close()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("srv.Close() hung on stalled pending connection")
	}

	drv.mu.Lock()
	defer drv.mu.Unlock()
	if drv.copiedImages != 1 || drv.pastedImages != 0 {
		t.Fatalf("expected copied=1 pasted=0, got copied=%d pasted=%d", drv.copiedImages, drv.pastedImages)
	}
	if len(drv.mouseEvents) < 2 || drv.mouseEvents[0] != "left:down" || drv.mouseEvents[1] != "left:up" {
		t.Fatalf("expected left:down then left:up on close, got %v", drv.mouseEvents)
	}
}

func itoa(p uint16) string {
	return string([]byte{
		byte('0' + p/10000),
		byte('0' + (p/1000)%10),
		byte('0' + (p/100)%10),
		byte('0' + (p/10)%10),
		byte('0' + p%10),
	})
}
