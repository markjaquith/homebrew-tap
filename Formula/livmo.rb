class Livmo < Formula
  desc "Local web app and CLI for printing DYMO labels"
  homepage "https://github.com/markjaquith/livmo"
  url "https://github.com/markjaquith/livmo/archive/refs/tags/v0.2.0.tar.gz"
  sha256 "e2b177265b14c99f02e1cc833efe6d069dd611721b018af75bc184c7c45d8897"

  head "https://github.com/markjaquith/livmo.git", branch: "main"

  depends_on "go" => :build
  depends_on "pkgconf" => :build
  depends_on "bun"
  depends_on "librsvg"
  depends_on "libusb"
  depends_on :macos

  def install
    bun = Formula["bun"].opt_bin/"bun"
    ENV.prepend_path "PATH", bun.dirname
    ENV.prepend_path "PATH", Formula["go"].opt_bin
    ENV.prepend_path "PATH", Formula["pkgconf"].opt_bin
    ENV.prepend_path "PKG_CONFIG_PATH", Formula["libusb"].opt_lib/"pkgconfig"
    # Homebrew's superenv forces "local", but tailnet/go.mod can require a newer Go patch release.
    ENV["GOTOOLCHAIN"] = "auto"

    system bun, "install", "--frozen-lockfile"
    system bun, "run", "build:package"
    libexec.install "build", "cli", "node_modules", "package.json"

    bin.mkpath
    (bin/"livmo").write <<~SH
      #!/bin/sh
      umask 077
      export PATH="#{Formula["librsvg"].opt_bin}:$PATH"
      export LIVMO_BUILD_DIR="#{libexec}/build"
      export LIVMO_CONFIG="${LIVMO_CONFIG:-#{etc}/livmo/config.toml}"
      export LIVMO_DATA_DIR="${LIVMO_DATA_DIR:-#{var}/livmo}"
      exec "#{bun}" --no-env-file "#{libexec}/cli/index.ts" "$@"
    SH
    (bin/"livmo").chmod 0755
  end

  def post_install
    [etc/"livmo", var/"livmo", var/"log/livmo"].each do |dir|
      dir.mkpath
      dir.chmod 0700
    end

    # An explicit LIVMO_CONFIG must exist, even when using all defaults.
    config = etc/"livmo/config.toml"
    unless config.exist?
      config.open("wx", 0600) do |file|
        file.puts <<~TOML
          [server]
          host = "127.0.0.1"
          port = 9595

          [tailscale]
          enabled = false
          hostname = "livmo"
        TOML
      end
    end
    config.chmod 0600
  end

  def caveats
    <<~EOS
      Choose one service mode. Run Livmo as the Homebrew owner, never as root.
        At login: brew services start livmo
        At boot:  sudo brew services start livmo --sudo-service-user="$(id -un)"
      For restart or stop, replace start in the same command. Stop the old
      service before switching modes or uninstalling. Do not also run livmo serve.

      Open http://127.0.0.1:9595 or run livmo open. Check with livmo doctor.
      Edit #{etc}/livmo/config.toml with livmo config edit, then restart.
      Data and Tailscale state: #{var}/livmo
      Logs: #{var}/log/livmo/

      Run livmo backup before upgrading. Stop the service, run
      brew upgrade #{"--fetch-HEAD " if build.head?}livmo, then start it again in the same mode.
      Config and data persist across upgrades; rolling back the formula
      does not restore the database.
    EOS
  end

  service do
    run [opt_bin/"livmo", "serve"]
    run_at_load true
    keep_alive true
    require_root false
    stop_timeout 35
    working_dir var/"livmo"
    log_path var/"log/livmo/stdout.log"
    error_log_path var/"log/livmo/stderr.log"
  end

  test do
    ENV["LIVMO_CONFIG"] = (testpath/"config.toml").to_s
    ENV["LIVMO_DATA_DIR"] = (testpath/"data").to_s
    (testpath/"config.toml").write("[server]\nport = 19595\n")
    (testpath/".env").write("LIVMO_CONFIG=missing.toml\n")
    config = JSON.parse(shell_output("#{bin}/livmo config show --json"))
    assert_equal 19595, config.fetch("port")
    assert_equal (testpath/"data/labels.sqlite").to_s, config.fetch("dbPath")
    assert_path_exists libexec/"build/handler.js"
    %w[livmo-usb livmo-tailnet].each do |helper|
      assert_predicate libexec/"build"/helper, :executable?
    end
  end
end
