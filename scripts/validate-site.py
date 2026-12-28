"""Check the site against the app source and immutable GitHub release."""
from pathlib import Path
import hashlib
import plistlib
import subprocess
import xml.etree.ElementTree as ET
import sys

site = Path('site')
info = plistlib.loads(Path('Resources/Info.plist').read_bytes())
version = info['CFBundleShortVersionString']
name = f'Staggert-{version}-arm64.zip'
url = f'https://github.com/SamSpring/Staggert/releases/download/v{version}/{name}'
html = (site / 'index.html').read_text()
assert f'href="{url}"' in html and f'href="{url}.sha256"' in html
assert (site / 'Staggert.png').read_bytes() == Path('Resources/Staggert.png').read_bytes()
assert {p.name for p in site.iterdir()} == {'index.html','plan.js','style.css','Staggert.png','appcast.xml'}
assert not any(p.is_symlink() for p in site.iterdir())
channel = ET.parse(site / 'appcast.xml').find('channel')
ns = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
assert channel.findtext(ns+'bundleIdentifier') == info['CFBundleIdentifier']
item = channel.find('item')
assert item.findtext(ns+'version') == info['CFBundleVersion']
assert item.findtext(ns+'shortVersionString') == version
assert item.findtext(ns+'hardwareRequirements') == 'arm64'
assert item.findtext(ns+'minimumSystemVersion') == info['LSMinimumSystemVersion']
archive = item.find('enclosure')
assert archive.get('url') == url and archive.get(ns+'edSignature')

def fetch(suffix):
    if len(sys.argv) == 2:
        return (Path(sys.argv[1]) / (name + suffix)).read_bytes()
    return subprocess.check_output(['curl','--proto','=https','--proto-redir','=https','-fsSL','--retry','3',url+suffix])

data = fetch('')
assert len(data) == int(archive.get('length'))
assert fetch('.sha256').decode().strip() == hashlib.sha256(data).hexdigest() + '  ' + name
print('Verified', name, len(data), 'bytes')
