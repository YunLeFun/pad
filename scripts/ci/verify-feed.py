"""Check a previously published Sparkle release before restoring R2."""
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def verify(data, signature):
    subprocess.run(['node', '-e', """
        const crypto = require('node:crypto')
        const key = crypto.createPublicKey({format: 'jwk', key: {
          kty: 'OKP', crv: 'Ed25519', x: Buffer.from(process.argv[1], 'base64').toString('base64url')
        }})
        const valid = crypto.verify(null, require('node:fs').readFileSync(0), key, Buffer.from(process.argv[2], 'base64'))
        process.exit(valid ? 0 : 1)
    """, public_key, signature], input=data, check=True)


version, build, directory = sys.argv[1:]
info = plistlib.loads(Path('apps/mac/Config/Info.plist').read_bytes())
public_key = info['SUPublicEDKey']
assets = Path(directory)
feed = (assets / 'appcast.xml').read_bytes()
body, marker, trailer = feed.rpartition(b'<!-- sparkle-signatures:')
match = re.fullmatch(rb'\s*edSignature: (\S+)\s+length: (\d+)\s*-->\s*', trailer)
require(marker and match and int(match[2]) == len(body), 'Invalid Sparkle signature footer')
verify(body, match[1].decode())
channel = ET.fromstring(body).find('channel')
ns = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
require(channel.findtext(ns + 'bundleIdentifier') == 'fun.yunle.pad.mac', 'Unexpected app')
item, = channel.findall('item')
require(item.findtext(ns + 'version') == build, 'Wrong build')
require(item.findtext(ns + 'shortVersionString') == version, 'Wrong version')
enclosure, = item.findall('enclosure')
name = f'YunPadMac-{version}.dmg'
dmg = (assets / name).read_bytes()
require(enclosure.get('url') == f'https://dl.yunle.fun/pad/macos-v{version}/{name}', 'Wrong download URL')
require(enclosure.get('length') == str(len(dmg)), 'Wrong download size')
verify(dmg, enclosure.attrib[ns + 'edSignature'])
