"""Match a stripped ELF64/Mach-O64 artifact to its exact symbol companion."""
import hashlib
from pathlib import Path
import struct


def region(data, offset, size):
    if offset < 0 or size < 0 or offset + size > len(data):
        raise RuntimeError("binary section extends beyond the file")
    return data[offset:offset + size]


def unpack(data, fmt, offset):
    return struct.unpack(fmt, region(data, offset, struct.calcsize(fmt)))


def name(raw):
    return raw.split(b"\0", 1)[0].decode("ascii")


def exports(data):
    """Strip may reorder trie nodes while retaining the same exported symbols."""
    if not data:
        return ()
    result = {}

    def uleb(position):
        value, shift = 0, 0
        while True:
            byte = region(data, position, 1)[0]
            position += 1
            value |= (byte & 0x7f) << shift
            if not byte & 0x80:
                return value, position
            shift += 7
            if shift >= 64:
                raise RuntimeError("invalid Mach-O export integer")

    def visit(position, prefix, ancestors):
        if position in ancestors or len(prefix) > len(data):
            raise RuntimeError("invalid Mach-O export trie")
        ancestors = ancestors | {position}
        size, position = uleb(position)
        if size:
            if prefix in result:
                raise RuntimeError("duplicate Mach-O export")
            result[prefix] = region(data, position, size)
        position += size
        count = region(data, position, 1)[0]
        position += 1
        for _ in range(count):
            end = data.find(b"\0", position)
            if end < 0:
                raise RuntimeError("unterminated Mach-O export name")
            label = data[position:end]
            child, position = uleb(end + 1)
            visit(child, prefix + label, ancestors)

    visit(0, b"", set())
    return tuple(sorted(result.items()))


def elf_segments(data, headers, phoff, attributes):
    ignored = [(40, 48), (58, 64)]  # section table metadata removed by strip
    relocatable_offsets = set()
    for i, (kind, flags, pos, vaddr, paddr, size, memory, align) in enumerate(headers):
        # A zero-initialized PT_TLS has no file image. GNU strip may move its
        # unused offset. Preserve the address, memory size and alignment.
        zero_tls = kind == 7 and size == 0
        # PT_RISCV_ATTRIBUTES points to a non-allocated section. LLVM strip
        # may move it. Compare its contents and every other header field.
        unmapped_attributes = (kind == 0x70000003 and attributes == [(pos, size)]
                               and flags == 4 and vaddr == paddr == 0 and align == 1 and size == memory > 0
                               and pos >= phoff + len(headers) * 56
                               and not any(load[0] == 1 and load[5] and pos < load[2] + load[5]
                                           and load[2] < pos + size for load in headers))
        if zero_tls or unmapped_attributes:
            relocatable_offsets.add(i)
            offset_field = phoff + i * 56 + 8
            ignored.append((offset_field, offset_field + 8))
    segments = []
    for i, header in enumerate(headers):
        pos = header[2]
        zero_tls = header[0] == 7 and header[5] == 0
        raw = bytearray() if zero_tls else bytearray(region(data, pos, header[5]))
        for start, end in ignored:
            for address in range(max(start, pos), min(end, pos + len(raw))):
                raw[address - pos] = 0
        normalized = list(header)
        if i in relocatable_offsets:
            normalized[2] = 0
        segments.append((tuple(normalized), bytes(raw)))
    return tuple(segments)


def sections(data):
    result = {}
    export_symbols = {}

    def add(key, address, size, flags, raw):
        if key in result:
            raise RuntimeError("duplicate runtime section")
        result[key] = (address, size, flags, raw)

    if data[:6] == b"\x7fELF\x02\x01":
        elf_kind, machine, version = unpack(data, "<HHI", 16)
        entry, = unpack(data, "<Q", 24)
        phoff, = unpack(data, "<Q", 32)
        phstride, phcount = unpack(data, "<HH", 54)
        if phcount and phstride != 56:
            raise RuntimeError("unsupported ELF program header table")
        program_headers = [unpack(data, "<IIQQQQQQ", phoff + i * phstride) for i in range(phcount)]
        offset, = unpack(data, "<Q", 40)
        stride, count, strings = unpack(data, "<HHH", 58)
        if stride != 64 or not count or strings >= count:
            raise RuntimeError("unsupported ELF section table")
        headers = [unpack(data, "<IIQQQQIIQQ", offset + i * stride) for i in range(count)]
        string_header = headers[strings]
        names = region(data, string_header[4], string_header[5])
        attributes = []
        for header in headers:
            label, kind, flags, address, pos, size, _, _, alignment, _ = header
            if machine == 243 and kind == 0x70000003 and flags == address == 0:
                if label < len(names) and name(names[label:]) == ".riscv.attributes":
                    attributes.append((pos, size))
            if not flags & 2:  # SHF_ALLOC, including executable and zero-fill sections
                continue
            if label >= len(names):
                raise RuntimeError("invalid ELF section name")
            add(name(names[label:]), address, size, (kind, flags, alignment),
                b"" if kind == 8 else region(data, pos, size))
        identity = ("ELF64", data[:16], elf_kind, machine, version, entry,
                    elf_segments(data, program_headers, phoff, attributes))
    elif data[:4] == b"\xcf\xfa\xed\xfe":
        cpu, subtype, kind, count, commands_size, flags = unpack(data, "<IIIIII", 4)
        position, end = 32, 32 + commands_size
        region(data, 32, commands_size)
        entry = None
        loader = []
        for _ in range(count):
            command, size = unpack(data, "<II", position)
            if size < 8 or position + size > end:
                raise RuntimeError("invalid Mach-O load command")
            if command == 0x19:  # LC_SEGMENT_64
                segment = unpack(data, "<II16sQQQQiiII", position)
                segment_name, nsects = name(segment[2]), segment[9]
                if segment_name not in {"__LINKEDIT", "__DWARF"}:
                    loader.append(segment)
                if 72 + nsects * 80 > size:
                    raise RuntimeError("invalid Mach-O section table")
                for i in range(nsects):
                    section = unpack(data, "<16s16sQQIIIIIIII", position + 72 + i * 80)
                    label, owner, address, length, pos, alignment, _, _, section_flags, _, _, _ = section
                    if segment_name == "__DWARF":
                        continue
                    zero_fill = section_flags & 0xff in {1, 0xc, 0x12}
                    add(name(owner) + "," + name(label), address, length,
                        (section_flags, alignment, segment[7], segment[8]),
                        b"" if zero_fill else region(data, pos, length))
            elif command == 0x80000028:  # LC_MAIN: entry offset within __TEXT
                entry = unpack(data, "<QQ", position + 8)
            elif command not in {0x2, 0xb, 0x1d, 0x26, 0x29}:  # symbols, signature, function/data maps
                record = bytearray(region(data, position, size))
                if command in {0x22, 0x80000022, 0x80000033, 0x80000034}:
                    record[8:] = b"\0" * (size - 8)  # compare payloads, independent of LINKEDIT offsets
                loader.append(bytes(record))
                if command in {0x22, 0x80000022}:  # dyld rebase/bind/export programs
                    fields = unpack(data, "<10I", position + 8)
                    for index, (offset, length) in enumerate(zip(fields[::2], fields[1::2])):
                        raw = region(data, offset, length)
                        if index == 4:
                            export_symbols.update(exports(raw))
                        else:
                            loader.append(raw)
                elif command in {0x80000033, 0x80000034}:  # exports trie / chained fixups
                    offset, length = unpack(data, "<II", position + 8)
                    raw = region(data, offset, length)
                    if command == 0x80000033:
                        export_symbols.update(exports(raw))
                    else:
                        loader.append(raw)
            position += size
        if position != end:
            raise RuntimeError("Mach-O load commands do not fill their declared size")
        identity = ("Mach-O64", cpu, subtype, kind, flags, entry, tuple(loader))
    else:
        raise RuntimeError("symbol companions require little-endian ELF64 or Mach-O64")
    if not result:
        raise RuntimeError("binary has no runtime sections")
    return identity, result, export_symbols


def verify_companion(artifact, companion):
    identity, actual, actual_exports = sections(Path(artifact).read_bytes())
    expected_identity, expected, expected_exports = sections(Path(companion).read_bytes())
    if identity != expected_identity:
        detail = ""
        if identity[0] == expected_identity[0] == "ELF64":
            for index, ((header, raw), (expected_header, expected_raw)) in enumerate(zip(identity[-1], expected_identity[-1])):
                if header != expected_header:
                    fields = ("type", "flags", "offset", "vaddr", "paddr", "filesz", "memsz", "align")
                    field = next(i for i, pair in enumerate(zip(header, expected_header)) if pair[0] != pair[1])
                    detail = f": segment {index} {fields[field]} actual={header[field]:#x} companion={expected_header[field]:#x}"
                    break
                if raw != expected_raw:
                    offset = next((i for i, pair in enumerate(zip(raw, expected_raw)) if pair[0] != pair[1]), min(len(raw), len(expected_raw)))
                    detail = f": segment {index} byte offset={offset:#x}"
                    break
        raise RuntimeError("symbol companion runtime layout mismatch" + detail)
    if actual.keys() != expected.keys():
        raise RuntimeError("symbol companion runtime layout mismatch: allocated section names differ")
    # Executable strip removes internal exports. Every retained export must still
    # identify the same address/flags; adding or changing an export is rejected.
    if not actual_exports.keys() <= expected_exports.keys() or any(expected_exports[key] != value for key, value in actual_exports.items()):
        raise RuntimeError("symbol companion export mismatch")
    for key, value in actual.items():
        if value != expected[key]:
            raise RuntimeError("symbol companion runtime section mismatch: " + key)
    digest = hashlib.sha256()
    for key, (address, size, flags, raw) in sorted(actual.items()):
        digest.update(repr((key, address, size, flags)).encode())
        digest.update(raw)
    return {"sha256": hashlib.sha256(Path(companion).read_bytes()).hexdigest(),
            "runtime_sections": len(actual), "runtime_sha256": digest.hexdigest(),
            "loader_sha256": hashlib.sha256(repr(identity).encode()).hexdigest(),
            "retained_exports": len(actual_exports)}
