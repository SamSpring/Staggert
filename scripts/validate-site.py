"""Check the site against the app source and immutable GitHub release."""
from pathlib import Path
import hashlib
import plistlib
import re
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
badge = 'macmenubar-dark.png'
# Landing pages and the original icons hosted on each app's site.
other_apps = [
    ('SpaceBar-Public', 'spacebar.png', '81945c2dd982f9d7cbaa8550cf5a6dbe0e5fb00c35b34a3f4d3d7f6e8424c5fd'),
    ('Retrolemetry', 'retrolemetry.png', 'd7c4ba2fc8097b6a22191f5f32fe53a97994dcae5f2a9b912a500208d9618b16'),
    ('T32X', 't32x.png', 'd8ebe7844788406bab50fa00c6a914512682bea803c54bbc3032e86d32de73a7'),
]
expected = {'index.html','plan.js','style.css','Staggert.png','appcast.xml',badge}
expected.update(icon for _, icon, _ in other_apps)
assert {p.name for p in site.iterdir()} == expected
assert not any(p.is_symlink() for p in site.iterdir())
nav, closing, rest = html.partition('<nav class="more-apps"')[2].partition('</nav>')
assert closing and '<footer>' in rest
assert '<h2 id="more-apps-title">More apps by SamSpring</h2>' in nav
cards = re.findall(r'<a\b[^>]*>.*?</a>', nav, re.DOTALL)
assert len(cards) == len(other_apps)
for (slug, icon, digest), card in zip(other_apps, cards):
    href = f'href="https://samspring.github.io/{slug}/"'
    assert href in card and html.count(href) == 1 and f'src="{icon}"' in card
    label = re.sub(r'<[^>]*>', '', card).strip()
    assert label.startswith(slug.removesuffix('-Public'))
    assert hashlib.sha256((site / icon).read_bytes()).hexdigest() == digest
    if slug == 'T32X':
        assert 'Build from source' in label
assert 'href="https://macmenubar.com/staggert/"' in html and f'src="{badge}"' in html
# Original 520 × 120 artwork supplied by MacMenuBar for the website.
assert hashlib.sha256((site / badge).read_bytes()).hexdigest() == '2fe4d934ce9e5081b73a21784abfa2abf27018f48a3cabd98bd020d38ec15c0a'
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
