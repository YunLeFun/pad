package mdns

import (
	"bytes"
	"encoding/binary"
	"net"
	"testing"
)

func buildQuery(txID uint16, name string, qType, qClass uint16) []byte {
	var buf bytes.Buffer
	var hdr [12]byte
	binary.BigEndian.PutUint16(hdr[0:2], txID)
	binary.BigEndian.PutUint16(hdr[4:6], 1)
	buf.Write(hdr[:])
	writeName(&buf, name)
	var tail [4]byte
	binary.BigEndian.PutUint16(tail[0:2], qType)
	binary.BigEndian.PutUint16(tail[2:4], qClass)
	buf.Write(tail[:])
	return buf.Bytes()
}

func TestMatchesAppleMDNSQueries(t *testing.T) {
	r := &Responder{
		serviceType:  "_yunpad._tcp.local.",
		instanceName: "MyPC._yunpad._tcp.local.",
		hostFQDN:     "MyPC.local.",
		port:         58956,
		txt:          []string{"v=2", "os=windows"},
	}

	// _services._dns-sd._udp.local. meta-query sent by Apple mDNSResponder
	qMeta := buildQuery(0x1234, dnsServicesName, typePTR, classIN)
	id, svc, meta, qu := r.matchesQuery(qMeta)
	if id != 0x1234 || svc || !meta || qu {
		t.Fatalf("unexpected meta match: id=%x svc=%v meta=%v qu=%v", id, svc, meta, qu)
	}

	// _yunpad._tcp.local. PTR multicast query
	qSvc := buildQuery(0x5678, "_yunpad._tcp.local.", typePTR, classIN)
	_, svc, meta, qu = r.matchesQuery(qSvc)
	if !svc || meta || qu {
		t.Fatalf("unexpected svc match: svc=%v meta=%v qu=%v", svc, meta, qu)
	}

	// QU unicast bit
	qQU := buildQuery(0x9ABC, "_yunpad._tcp.local.", typePTR, 0x8001)
	id, svc, _, qu = r.matchesQuery(qQU)
	if id != 0x9ABC || !svc || !qu {
		t.Fatalf("unexpected QU match: id=%x svc=%v qu=%v", id, svc, qu)
	}

	// Multicast response must have txID == 0 (RFC 6762 §18.1)
	resp := r.buildResponse(0, 120, []net.IP{net.ParseIP("192.168.1.10")}, false)
	if len(resp) < 12 || binary.BigEndian.Uint16(resp[0:2]) != 0 {
		t.Fatalf("expected txID 0 in multicast response")
	}
	if binary.BigEndian.Uint16(resp[6:8]) != 4 {
		t.Fatalf("expected 4 answers (PTR, SRV, TXT, A), got %d", binary.BigEndian.Uint16(resp[6:8]))
	}

	metaResp := r.buildResponse(0, 120, []net.IP{net.ParseIP("192.168.1.10")}, true)
	if len(metaResp) < 12 || binary.BigEndian.Uint16(metaResp[6:8]) != 1 {
		t.Fatalf("expected 1 meta PTR answer")
	}
}
