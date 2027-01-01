cask "mimiky" do
  version "0.1.0"
  sha256 :no_check

  url "https://github.com/RshiaRahmani/Mimiky/releases/download/v#{version}/Mimiky-#{version}-arm64.dmg"
  name "Mimiky"
  desc "Offline-first dictation and live streaming translation menu bar app powered by TinyASR"
  homepage "https://github.com/RshiaRahmani/Mimiky"

  depends_on macos: ">= :tahoe"
  depends_on arch: :arm64

  app "Mimiky.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/Mimiky.app"],
                   must_succeed: false
    support_backend = "#{Dir.home}/Library/Application Support/Mimiky/backend"
    system_command "/bin/mkdir", args: ["-p", support_backend]
    system_command "/bin/cp",
                   args: ["#{appdir}/Mimiky.app/Contents/Resources/backend/stt_helper.py", "#{support_backend}/stt_helper.py"]
    system_command "/bin/cp",
                   args: ["#{appdir}/Mimiky.app/Contents/Resources/backend/pyproject.toml", "#{support_backend}/pyproject.toml"]
    system_command "/bin/bash",
                   args: ["-c", <<~SH
                     if command -v uv >/dev/null 2>&1; then
                       [ -x "#{support_backend}/.venv/bin/python" ] || uv venv "#{support_backend}/.venv" --python 3.13
                       uv pip install --python "#{support_backend}/.venv/bin/python" --only-binary=:all: tinyasr==0.2.0
                     else
                       [ -x "#{support_backend}/.venv/bin/python" ] || python3 -m venv "#{support_backend}/.venv"
                       "#{support_backend}/.venv/bin/pip" install --quiet --only-binary=:all: tinyasr==0.2.0
                     fi
                   SH
                   ]
  end

  zap trash: [
    "~/Library/Application Support/Mimiky",
    "~/Library/Caches/tinyasr",
  ]
end
