# frozen_string_literal: true

module Feral
  module ReleasePackaging
    SCRIPT = "tools/package-release.py"
    MANIFEST = "packaging/release.json"
    FILES = [SCRIPT, MANIFEST].freeze

    def release_packaging
      edit("release", "Install portable release packaging",
           "Declare curated build artifacts in `#{MANIFEST}`, build them, and run `feral release` or `python3 #{SCRIPT}`. Release output is local, with SHA-256 and JSON inventory; nothing is published.") do |_document|
        FILES.each do |path|
          parent = File.dirname(File.join(@project.root, path))
          until parent == @project.root
            raise Error, "unsafe release directory: #{parent}" if File.symlink?(parent) ||
              (File.exist?(parent) && !File.directory?(parent))
            parent = File.dirname(parent)
          end
        end
        scaffold(MANIFEST, JSON.pretty_generate({
          "schema"=>1, "name"=>@project.name, "version"=>"0.1.0", "artifacts"=>[]
        }) + "\n")
        full = File.join(@project.root, SCRIPT)
        if File.exist?(full) || File.symlink?(full)
          raise Error, "conflicting release script" unless File.file?(full) && File.realpath(full) == full && File.binread(full) == ReleasePackaging.script
        end
        scaffold(SCRIPT, ReleasePackaging.script)
      end
    end

    def self.script
      <<~'PYTHON'
        #!/usr/bin/env python3
        """Package explicitly curated artifacts; never discover or publish builds."""
        import hashlib
        import json
        import os
        from pathlib import Path
        import re
        import shutil
        import stat
        import tempfile
        import zipfile

        ROOT = Path(__file__).resolve().parent.parent
        TOKEN = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]*")

        def token(value):
            if not isinstance(value, str) or not TOKEN.fullmatch(value):
                raise ValueError(f"Invalid release identifier: {value!r}")
            return value

        def source_path(value):
            path = Path(value)
            if path.is_absolute() or ".." in path.parts or not path.parts:
                raise ValueError(f"Expected project-relative source: {value}")
            full = ROOT / path
            if full.resolve(strict=True) != full or not full.exists():
                raise ValueError(f"Symlink or missing source: {value}")
            releases = ROOT / "build/releases"
            if full == releases or releases in full.parents or full in releases.parents:
                raise ValueError("Source overlaps release output")
            return full

        def checksum(path):
            with path.open("rb") as stream:
                return hashlib.file_digest(stream, "sha256").hexdigest()

        def archive(source, output):
            files = sorted(source.rglob("*"))
            with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED,
                                 compresslevel=9) as bundle:
                count = 0
                for path in files:
                    if path.is_symlink():
                        raise ValueError(f"Symlink in staged input: {path}")
                    if path.is_dir():
                        continue
                    if not path.is_file():
                        raise ValueError(f"Not a regular file: {path}")
                    info = zipfile.ZipInfo(path.relative_to(source).as_posix(), (1980, 1, 1, 0, 0, 0))
                    info.create_system = 3
                    mode = 0o755 if path.stat().st_mode & stat.S_IXUSR else 0o644
                    info.external_attr = (stat.S_IFREG | mode) << 16
                    info.compress_type = zipfile.ZIP_DEFLATED
                    with path.open("rb") as data, bundle.open(info, "w", force_zip64=True) as dest:
                        shutil.copyfileobj(data, dest)
                    count += 1
                if not count:
                    raise ValueError("Cannot package an empty staging directory")

        def main():
            manifest = json.loads((ROOT / "packaging/release.json").read_text())
            if set(manifest) != {"schema", "name", "version", "artifacts"} or manifest["schema"] != 1:
                raise ValueError("Unsupported release manifest")
            name, version = token(manifest["name"]), token(manifest["version"])
            entries = manifest["artifacts"]
            if not isinstance(entries, list) or not entries:
                raise ValueError("Declare at least one curated artifact")
            target = ROOT / "build/releases" / name / version
            if target.resolve() != target:
                raise ValueError("Release destination traverses a symlink")
            target.parent.mkdir(parents=True, exist_ok=True)
            inventory = []
            with tempfile.TemporaryDirectory(prefix=".release-", dir=target.parent) as temporary:
                stage = Path(temporary)
                used = set()
                for entry in entries:
                    if set(entry) != {"platform", "architecture", "source", "format"}:
                        raise ValueError("Invalid artifact fields")
                    platform, architecture = token(entry["platform"]), token(entry["architecture"])
                    source = source_path(entry["source"])
                    fmt = entry["format"]
                    if fmt not in {"zip", "deb", "apk", "appimage", "tar.gz"}:
                        raise ValueError(f"Unsupported format: {fmt}")
                    filename = f"{name}-{version}-{platform}-{architecture}.{fmt}"
                    if filename.casefold() in used:
                        raise ValueError(f"Duplicate output: {filename}")
                    used.add(filename.casefold())
                    output = stage / filename
                    if source.is_dir() and fmt == "zip":
                        archive(source, output)
                    elif source.is_file() and source.name.lower().endswith("." + fmt):
                        shutil.copyfile(source, output)
                    else:
                        raise ValueError(f"Source does not match format: {source}")
                    inventory.append({"filename": filename, "platform": platform,
                                      "architecture": architecture, "format": fmt,
                                      "bytes": output.stat().st_size, "sha256": checksum(output)})
                inventory.sort(key=lambda row: row["filename"])
                (stage / "manifest.json").write_text(json.dumps({
                    "schema": 1, "name": name, "version": version, "artifacts": inventory
                }, indent=2) + "\n")
                (stage / "SHA256SUMS").write_text("".join(
                    f'{row["sha256"]}  {row["filename"]}\n' for row in inventory))
                if target.exists():
                    if not target.is_dir() or {p.name for p in target.iterdir()} != {p.name for p in stage.iterdir()}:
                        raise ValueError("Release already exists with different files; bump version")
                    if any(not (target / p.name).is_file() or (target / p.name).is_symlink()
                           or checksum(target / p.name) != checksum(p) for p in stage.iterdir()):
                        raise ValueError("Release already exists with different bytes; bump version")
                else:
                    os.rename(stage, target)
            print(target)

        if __name__ == "__main__":
            try:
                main()
            except (OSError, ValueError, TypeError, KeyError) as error:
                raise SystemExit(str(error))
      PYTHON
    end
  end
end
