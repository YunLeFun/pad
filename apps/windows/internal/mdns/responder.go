package mdns

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"net"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	mdnsAddr        = "224.0.0.251:5353"
	dnsServicesName = "_services._dns-sd._udp.local."

	typeA   uint16 = 1
	typePTR uint16 = 12
	typeTXT uint16 = 16
	typeSRV uint16 = 33
	typeANY uint16 = 255

	classIN    uint16 = 1
	classFlush uint16 = 0x8001
)

type ifaceSocket struct {
	iface net.Interface
	ip    net.IP
	conn  *net.UDPConn
}

// Responder is a zero-dependency RFC 6762 mDNS responder advertising `_yunpad._tcp.local.`
// across every active non-loopback IPv4 interface (compatible with Apple mDNSResponder & Android NSD).
type Responder struct {
	serviceType  string // e.g. "_yunpad._tcp.local."
	instanceName string // e.g. "MyPC._yunpad._tcp.local."
	hostFQDN     string // e.g. "MyPC.local."
	port         uint16
	txt          []string

	mu      sync.Mutex
	sockets []ifaceSocket
	ipKey   string
	mcast   *net.UDPAddr
	stopCh  chan struct{}
	wg      sync.WaitGroup
	sockWG  sync.WaitGroup
}

func Start(serviceType, instance, hostname string, port uint16) (*Responder, error) {
	svc := strings.TrimSuffix(serviceType, ".") + ".local."
	inst := sanitizeLabel(instance) + "." + svc
	host := sanitizeLabel(hostname) + ".local."

	mcast, err := net.ResolveUDPAddr("udp4", mdnsAddr)
	if err != nil {
		return nil, err
	}

	r := &Responder{
		serviceType:  svc,
		instanceName: inst,
		hostFQDN:     host,
		port:         port,
		txt:          []string{"v=2", "os=windows"},
		mcast:        mcast,
		stopCh:       make(chan struct{}),
	}

	// Bind currently available interfaces; if Wi-Fi connects later, announceLoop rebuilds sockets automatically.
	r.rebuildSocketsIfChanged(true)

	r.wg.Add(1)
	go r.announceLoop()

	return r, nil
}

func interfacesKey(entries []ifaceIP) string {
	parts := make([]string, 0, len(entries))
	for _, e := range entries {
		parts = append(parts, e.iface.Name+"="+e.ip.String())
	}
	sort.Strings(parts)
	return strings.Join(parts, ",")
}

func (r *Responder) rebuildSocketsIfChanged(force bool) bool {
	entries := activeLANInterfaces()
	key := interfacesKey(entries)
	r.mu.Lock()
	if !force && key == r.ipKey {
		r.mu.Unlock()
		return false
	}
	oldSockets := r.sockets
	r.sockets = nil
	r.ipKey = key
	r.mu.Unlock()

	for _, s := range oldSockets {
		_ = s.conn.Close()
	}
	if len(entries) == 0 {
		return true
	}

	var next []ifaceSocket
	for _, entry := range entries {
		conn, err := openMulticastConn(entry.iface, r.mcast)
		if err != nil {
			continue
		}
		next = append(next, ifaceSocket{
			iface: entry.iface,
			ip:    entry.ip,
			conn:  conn,
		})
	}
	if len(next) == 0 {
		conn, err := net.ListenMulticastUDP("udp4", nil, r.mcast)
		if err == nil {
			_ = conn.SetReadBuffer(65536)
			next = append(next, ifaceSocket{
				ip:   entries[0].ip,
				conn: conn,
			})
		}
	}

	r.mu.Lock()
	select {
	case <-r.stopCh:
		r.mu.Unlock()
		for _, s := range next {
			_ = s.conn.Close()
		}
		return false
	default:
		r.sockets = next
	}
	r.mu.Unlock()

	for _, s := range next {
		r.sockWG.Add(1)
		go r.serve(s)
	}
	return len(next) > 0
}

func openMulticastConn(iface net.Interface, mcast *net.UDPAddr) (*net.UDPConn, error) {
	lc := net.ListenConfig{Control: setReuseAddr}
	pc, err := lc.ListenPacket(context.Background(), "udp4", "0.0.0.0:5353")
	if err != nil {
		// Fallback to interface-scoped ListenMulticastUDP if SO_REUSEADDR bind on 5353 fails.
		conn, err2 := net.ListenMulticastUDP("udp4", &iface, mcast)
		if err2 != nil {
			return nil, err
		}
		_ = conn.SetReadBuffer(65536)
		return conn, nil
	}
	udpConn, ok := pc.(*net.UDPConn)
	if !ok {
		_ = pc.Close()
		return nil, errors.New("unexpected packet conn type")
	}
	// Attempt to join multicast group on this interface using a multicast-joined socket for receiving.
	_ = udpConn.Close()
	conn, err := net.ListenMulticastUDP("udp4", &iface, mcast)
	if err != nil {
		return nil, err
	}
	_ = conn.SetReadBuffer(65536)
	return conn, nil
}

func (r *Responder) Stop() {
	select {
	case <-r.stopCh:
		return
	default:
		close(r.stopCh)
	}
	r.announceAll(0) // Goodbye packet
	r.mu.Lock()
	socks := r.sockets
	r.sockets = nil
	r.mu.Unlock()
	for _, s := range socks {
		_ = s.conn.Close()
	}
	r.wg.Wait()
	r.sockWG.Wait()
}

func (r *Responder) announceLoop() {
	defer r.wg.Done()
	for i := 0; i < 3; i++ {
		r.announceAll(120)
		select {
		case <-r.stopCh:
			return
		case <-time.After(750 * time.Millisecond):
		}
	}
	ticker := time.NewTicker(15 * time.Second)
	defer ticker.Stop()
	lastAnnounce := time.Now()
	for {
		select {
		case <-r.stopCh:
			return
		case <-ticker.C:
			changed := r.rebuildSocketsIfChanged(false)
			if changed || time.Since(lastAnnounce) >= 45*time.Second {
				r.announceAll(120)
				lastAnnounce = time.Now()
			}
		}
	}
}

func (r *Responder) announceAll(ttl uint32) {
	r.mu.Lock()
	socks := append([]ifaceSocket(nil), r.sockets...)
	r.mu.Unlock()
	for _, s := range socks {
		pkt := r.buildResponse(0, ttl, []net.IP{s.ip}, false)
		if len(pkt) > 0 {
			_, _ = s.conn.WriteToUDP(pkt, r.mcast)
		}
	}
}

func (r *Responder) serve(s ifaceSocket) {
	defer r.sockWG.Done()
	buf := make([]byte, 4096)
	for {
		n, src, err := s.conn.ReadFromUDP(buf)
		if err != nil {
			return
		}
		txID, matchService, matchMeta, unicast := r.matchesQuery(buf[:n])
		if !matchService && !matchMeta {
			continue
		}
		// RFC 6762 §18.1: multicast responses MUST use txID = 0.
		respID := uint16(0)
		if unicast {
			respID = txID
		}
		pkt := r.buildResponse(respID, 120, []net.IP{s.ip}, matchMeta && !matchService)
		if len(pkt) == 0 {
			continue
		}
		if unicast && src != nil {
			_, _ = s.conn.WriteToUDP(pkt, src)
		} else {
			_, _ = s.conn.WriteToUDP(pkt, r.mcast)
		}
	}
}

func (r *Responder) matchesQuery(pkt []byte) (txID uint16, matchService bool, matchMeta bool, unicast bool) {
	if len(pkt) < 12 {
		return 0, false, false, false
	}
	flags := binary.BigEndian.Uint16(pkt[2:4])
	if (flags & 0x8000) != 0 {
		return 0, false, false, false // Ignore responses
	}
	txID = binary.BigEndian.Uint16(pkt[0:2])
	qdCount := int(binary.BigEndian.Uint16(pkt[4:6]))
	offset := 12
	for i := 0; i < qdCount; i++ {
		name, next, err := decodeDNSName(pkt, offset)
		if err != nil || next+4 > len(pkt) {
			return 0, false, false, false
		}
		qType := binary.BigEndian.Uint16(pkt[next : next+2])
		qClass := binary.BigEndian.Uint16(pkt[next+2 : next+4])
		offset = next + 4
		lower := strings.ToLower(name)
		if lower == dnsServicesName && (qType == typePTR || qType == typeANY) {
			matchMeta = true
		} else if lower == strings.ToLower(r.serviceType) && (qType == typePTR || qType == typeANY) {
			matchService = true
		} else if lower == strings.ToLower(r.instanceName) && (qType == typeSRV || qType == typeTXT || qType == typeANY) {
			matchService = true
		} else if lower == strings.ToLower(r.hostFQDN) && (qType == typeA || qType == typeANY) {
			matchService = true
		}
		if (qClass & 0x8000) != 0 {
			unicast = true
		}
	}
	return txID, matchService, matchMeta, unicast
}

func (r *Responder) buildResponse(txID uint16, ttl uint32, ips []net.IP, metaOnly bool) []byte {
	var validIPs []net.IP
	for _, ip := range ips {
		if ip4 := ip.To4(); ip4 != nil {
			validIPs = append(validIPs, ip4)
		}
	}
	if !metaOnly && len(validIPs) == 0 {
		return nil
	}

	var buf bytes.Buffer
	var hdr [12]byte
	binary.BigEndian.PutUint16(hdr[0:2], txID)
	binary.BigEndian.PutUint16(hdr[2:4], 0x8400) // Response, Authoritative
	answerCount := uint16(1)
	if !metaOnly {
		answerCount = uint16(3 + len(validIPs)) // PTR + SRV + TXT + A
	}
	binary.BigEndian.PutUint16(hdr[6:8], answerCount)
	buf.Write(hdr[:])

	if metaOnly {
		// _services._dns-sd._udp.local. PTR _yunpad._tcp.local.
		writeName(&buf, dnsServicesName)
		writeRRHeader(&buf, typePTR, classIN, ttl)
		var ptrData bytes.Buffer
		writeName(&ptrData, r.serviceType)
		writeRData(&buf, ptrData.Bytes())
		return buf.Bytes()
	}

	// PTR: _yunpad._tcp.local. -> <instance>
	writeName(&buf, r.serviceType)
	writeRRHeader(&buf, typePTR, classIN, ttl)
	var ptrData bytes.Buffer
	writeName(&ptrData, r.instanceName)
	writeRData(&buf, ptrData.Bytes())

	// SRV: <instance> -> host:port
	writeName(&buf, r.instanceName)
	writeRRHeader(&buf, typeSRV, classFlush, ttl)
	var srvData bytes.Buffer
	var srvHead [6]byte // priority=0, weight=0, port
	binary.BigEndian.PutUint16(srvHead[4:6], r.port)
	srvData.Write(srvHead[:])
	writeName(&srvData, r.hostFQDN)
	writeRData(&buf, srvData.Bytes())

	// TXT
	writeName(&buf, r.instanceName)
	writeRRHeader(&buf, typeTXT, classFlush, ttl)
	var txtData bytes.Buffer
	for _, entry := range r.txt {
		if len(entry) > 255 {
			continue
		}
		txtData.WriteByte(byte(len(entry)))
		txtData.WriteString(entry)
	}
	writeRData(&buf, txtData.Bytes())

	// A records
	for _, ip4 := range validIPs {
		writeName(&buf, r.hostFQDN)
		writeRRHeader(&buf, typeA, classFlush, ttl)
		writeRData(&buf, ip4)
	}
	return buf.Bytes()
}

func writeRRHeader(buf *bytes.Buffer, rrType, rrClass uint16, ttl uint32) {
	var h [8]byte
	binary.BigEndian.PutUint16(h[0:2], rrType)
	binary.BigEndian.PutUint16(h[2:4], rrClass)
	binary.BigEndian.PutUint32(h[4:8], ttl)
	buf.Write(h[:])
}

func writeRData(buf *bytes.Buffer, data []byte) {
	var l [2]byte
	binary.BigEndian.PutUint16(l[:], uint16(len(data)))
	buf.Write(l[:])
	buf.Write(data)
}

func writeName(buf *bytes.Buffer, name string) {
	for _, label := range strings.Split(strings.Trim(name, "."), ".") {
		if label == "" {
			continue
		}
		if len(label) > 63 {
			label = label[:63]
		}
		buf.WriteByte(byte(len(label)))
		buf.WriteString(label)
	}
	buf.WriteByte(0)
}

func decodeDNSName(pkt []byte, offset int) (string, int, error) {
	var labels []string
	jumped := false
	endOffset := offset
	for steps := 0; steps < 64; steps++ {
		if offset >= len(pkt) {
			return "", 0, errors.New("dns name truncated")
		}
		b := int(pkt[offset])
		if b == 0 {
			if !jumped {
				endOffset = offset + 1
			}
			return strings.Join(labels, ".") + ".", endOffset, nil
		}
		if (b & 0xC0) == 0xC0 {
			if offset+1 >= len(pkt) {
				return "", 0, errors.New("dns pointer truncated")
			}
			ptr := ((b & 0x3F) << 8) | int(pkt[offset+1])
			if !jumped {
				endOffset = offset + 2
				jumped = true
			}
			offset = ptr
			continue
		}
		offset++
		if offset+b > len(pkt) {
			return "", 0, errors.New("dns label truncated")
		}
		labels = append(labels, string(pkt[offset:offset+b]))
		offset += b
	}
	return "", 0, errors.New("dns pointer loop")
}

func sanitizeLabel(s string) string {
	s = strings.TrimSpace(strings.ReplaceAll(s, ".", "-"))
	if s == "" {
		return "YunPad-Windows"
	}
	if len(s) > 63 {
		return s[:63]
	}
	return s
}

type ifaceIP struct {
	iface net.Interface
	ip    net.IP
}

func ActiveLANIPv4Strings() []string {
	entries := activeLANInterfaces()
	out := make([]string, 0, len(entries))
	for _, e := range entries {
		out = append(out, e.ip.String())
	}
	return out
}

func activeLANInterfaces() []ifaceIP {
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil
	}
	var out []ifaceIP
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 || iface.Flags&net.FlagMulticast == 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			ipNet, ok := a.(*net.IPNet)
			if !ok {
				continue
			}
			ip4 := ipNet.IP.To4()
			if ip4 == nil || ip4.IsLoopback() || ip4.IsLinkLocalUnicast() {
				continue
			}
			out = append(out, ifaceIP{iface: iface, ip: ip4})
			break
		}
	}
	return out
}
