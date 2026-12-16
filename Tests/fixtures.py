import ctypes
import io
import math
import struct
import sys
import wave
import zlib
from pathlib import Path


def integer(value, size=4):
    return value.to_bytes(size, "big")


def checksum(data):
    return integer(zlib.adler32(data))


def compress(data, compression=2):
    output = data
    if compression == 2:
        output = zlib.compress(data)
    if compression == 1:
        library = ctypes.CDLL("/opt/homebrew/opt/lzo/lib/liblzo2.dylib")
        buffer = ctypes.create_string_buffer(len(data) * 2 + 128)
        length = ctypes.c_size_t(len(buffer))
        work = ctypes.create_string_buffer(1024 * 1024)
        status = library.lzo1x_1_compress(data, len(data), buffer, ctypes.byref(length), work)
        assert status == 0
        output = buffer.raw[:length.value]
    return integer(compression)[::-1] + checksum(data) + output


def dictionary(path, title, entries, legacy=False, compression=2):
    resource = path.suffix.lower() == ".mdd"
    encoding = "utf-16le" if resource else "utf-8"
    padding = b"\0" * (2 if resource else 1)
    version = "1.2" if legacy else "2.0"
    element = "Library_Data" if resource else "Dictionary"
    header = f'<{element} GeneratedByEngineVersion="{version}" RequiredEngineVersion="{version}" Encoding="{encoding}" Encrypted="No" Title="{title}" Description="Fixture" Left2Right="Yes" />\r\n\0'.encode("utf-16le")
    width = 4 if legacy else 8
    contents = integer(len(header)) + header + checksum(header)[::-1]
    names = sorted(entries)
    keys = bytearray()
    body = bytearray()
    for word in names:
        keys.extend(integer(len(body), width) + word.encode(encoding) + padding)
        body.extend(entries[word] if resource else entries[word].encode(encoding) + padding)
    key_block = compress(bytes(keys), compression)
    index = integer(len(entries), width)
    for name in (names[0], names[-1]):
        encoded = name.encode(encoding)
        index += integer(len(encoded) // len(padding), 1 if legacy else 2) + encoded
        if not legacy:
            index += padding
    index += integer(len(key_block), width) + integer(len(keys), width)
    packed = index if legacy else compress(index)
    metadata = integer(1, width) + integer(len(entries), width)
    if not legacy:
        metadata += integer(len(index), width)
    metadata += integer(len(packed), width) + integer(len(key_block), width)
    contents += metadata + (b"" if legacy else checksum(metadata)) + packed + key_block
    chunks = [bytes(body[:31])] + [bytes(body[n:n + 65536]) for n in range(31, len(body), 65536)]
    blocks = [compress(chunk, compression) for chunk in chunks]
    info = b"".join(integer(len(b), width) + integer(len(c), width) for b, c in zip(blocks, chunks))
    contents += b"".join(integer(n, width) for n in (len(chunks), len(entries), len(info), sum(map(len, blocks))))
    path.write_bytes(contents + info + b"".join(blocks))


def make_audio():
    output = io.BytesIO()
    with wave.open(output, "wb") as audio:
        audio.setparams((1, 2, 16000, 0, "NONE", ""))
        audio.writeframes(b"".join(struct.pack("<h", int(1500 * math.sin(i * 0.12))) for i in range(6000)))
    return output.getvalue()


def generate(root):
    root.mkdir(parents=True)
    book = root / "Harbor.mdx"
    dictionary(book, "英汉详解", {
        "drift": '<link rel="stylesheet" href="style.css"><h2>drift</h2><p class="definition">随风或水流漂移</p><div class="examples"><i>Waves drift toward the shore.</i></div><p class="tone">随风或水流漂移，漂流</p><p>A paper boat drifted under the bridge.</p><img src="boat.svg"><a href="entry://harbor">harbor</a> <a href="sound://voice.wav">发音</a>',
        "drift off": "渐渐睡去",
        "driftwood": "浮木",
        "drifted": "@@@LINK=drift",
        "loop": "@@@LINK=loop",
        "harbor": "港口，避风港",
        "résumé": "个人简历",
        "纸船": "paper boat",
    })
    dictionary(root / "Harbor.mdd", "Assets", {"\\style.css": b".tone{color:rgb(18,99,134)}.definition{color:#080300!important}.examples{background:#f9fbf9;border-left:3px solid #eee}.examples i{color:#007070}", "\\voice.wav": make_audio()})
    dictionary(root / "Harbor.1.mdd", "Images", {"\\boat.svg": b'<svg xmlns="http://www.w3.org/2000/svg" width="96" height="36"><path d="M0 10 L96 0 77 33 20 33Z" fill="#679eb7"/></svg>'})
    dictionary(root / "Atlas.mdx", "English Notes", {"drift": 'To move slowly with the current.<img src="boat.svg">', "drifter": "A person who travels from place to place."}, True, 1)
    dictionary(root / "Atlas.mdd", "Images", {"\\boat.svg": b'<svg xmlns="http://www.w3.org/2000/svg" width="31" height="30"><circle cx="15" cy="15" r="13" fill="teal"/></svg>'})
    (root / "Broken.mdx").write_bytes(book.read_bytes()[:-34])
    old = root / "previous"
    old.mkdir()
    (old / "history").write_text("1 old phrase\n2 canoe\n")
    (old / "favorites").write_text("<root><folder><headword>river</headword></folder></root>")
    (old / "config").write_text(f'<config><paths><path recursive="1">{root}</path></paths><dictionaryOrder><dictionary name="English Notes">b</dictionary><dictionary name="英汉详解">a</dictionary></dictionaryOrder></config>')


if __name__ == "__main__":
    generate(Path(sys.argv[1]))
