{
  config,
  pkgs,
  ...
}:
let
  baseName = "home.lolicon.cyou";
  meslo = "${pkgs.meslo-lgs-nf}/share/fonts/truetype/MesloLGS NF";
  # Wide touch screens with a desktop user agent miss Zellij's mobile
  # detection. Expose its own switch without forcing single-pane mode.
  mobileSwitch = pkgs.writeText "terminal-touch.css" ''
    @media (any-pointer: coarse) {
      body:not(.zj-mobile-active):not(.zj-mobile-standalone) #zj-mobile-return {
        display: block !important;
      }
    }
  '';
  # Zellij 0.46 exposes its xterm.js instance after login. Wait for both
  # faces before measuring cells so WebGL doesn't cache fallback glyphs.
  terminalFont = pkgs.writeText "terminal-font.js" ''
    const container = document.getElementById("terminal");
    const observer = new MutationObserver(async () => {
      const term = window.term;
      if (!term) return;
      observer.disconnect();
      const faces = await Promise.all([
        new FontFace("MesloLGS NF", "url(/meslo.ttf)").load(),
        new FontFace("MesloLGS NF", "url(/meslo-bold.ttf)", { weight: "700" }).load(),
      ]);
      for (const face of faces) document.fonts.add(face);
      term.options.fontFamily = '"MesloLGS NF", monospace';
      window.dispatchEvent(new Event("resize"));
    });
    observer.observe(container, { childList: true });
  '';
  lanHTTPS = {
    addr = "192.168.114.167";
    port = 443;
    ssl = true;
  };
  vncHTTPS = lanHTTPS // {
    port = 34512;
  };
  rejectUnknown = {
    default = true;
    rejectSSL = true;
    extraConfig = "return 444;";
  };
  tailnetHTTPS = {
    addr = "100.112.3.53";
    port = 443;
    ssl = true;
  };
in
{
  # Binding to the Tailscale address alone doesn't restrict the ingress interface.
  networking.nftables.tables.tailnet_https = {
    family = "inet";
    content = ''
      chain input {
        type filter hook input priority filter; policy accept;
        iifname != "tailscale0" ip daddr ${tailnetHTTPS.addr} tcp dport ${toString tailnetHTTPS.port} drop
      }
    '';
  };

  # nginx binds to the Tailscale IP (100.112.3.53), so it must wait for
  # tailscaled to bring up the tailscale0 interface before starting.
  # tailscaled.service alone is not enough — the interface may not have an IP yet.
  systemd.services.tailscale-online = {
    description = "Wait for Tailscale interface to be online";
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.iproute2 ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for i in $(seq 1 120); do
        if ip -4 addr show tailscale0 2>/dev/null | grep -q 'inet '; then
          echo "tailscale0 has an IPv4 address"
          exit 0
        fi
        sleep 1
      done
      echo "Timed out waiting for tailscale0 IPv4 address" >&2
      exit 1
    '';
  };

  systemd.services.nginx = {
    after = [ "tailscale-online.service" ];
    wants = [ "tailscale-online.service" ];
  };
  users.users.nginx.extraGroups = [ "qbittorrent" ];

  services.nginx = {
    enable = true;
    defaultSSLListenPort = 21443;

    # Optimize
    recommendedBrotliSettings = true;
    recommendedGzipSettings = true;
    recommendedOptimisation = true;

    appendHttpConfig = ''
      log_format by_site '$remote_addr - $remote_user [$time_local] '
                         'host="$host" site="$server_name" port=$server_port '
                         '"$request" $status $body_bytes_sent "$http_referer" "$http_user_agent"';
      access_log /var/log/nginx/access.log by_site;
    '';

    virtualHosts = {
      # Defaults are per address and port. Cover wildcard 80/21443 separately.
      "_" = rejectUnknown;
      "private-default" = rejectUnknown // {
        serverName = "_";
        listen = [
          lanHTTPS
          vncHTTPS
          tailnetHTTPS
        ];
      };

      "http-to-https-21443" = {
        serverName = "rin.${baseName}";
        serverAliases = [
          "rin-cm.${baseName}"
        ];
        locations."/".return = "301 https://$host:21443$request_uri";
      };

      "http-to-https-34512" = {
        serverName = "vnc-int.${baseName}";
        locations."/".return = "301 https://$host:34512$request_uri";
      };

      # All networks
      "immich" = {
        onlySSL = true;
        sslCertificate = config.age.secrets.loli-cer.path;
        sslCertificateKey = config.age.secrets.loli-priv.path;
        serverName = "rin.${baseName}";
        serverAliases = [
          "rin-cm.${baseName}"
          "intra-immich.${baseName}"
        ];
        locations."/" = {
          proxyPass = "http://127.0.0.1:2283/";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;

            client_max_body_size 2G;

            error_page 497 https://$host:$server_port$request_uri;
          '';
        };
      };

      # Only intra network
      "home-assistant" = {
        onlySSL = true;
        serverName = "ha.${baseName}";
        sslCertificate = config.age.secrets.loli-cer.path;
        sslCertificateKey = config.age.secrets.loli-priv.path;
        listen = [ lanHTTPS ];
        locations."/" = {
          proxyPass = "http://127.0.0.1:18123/";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;

            proxy_buffering off;
            proxy_read_timeout 3600s;
          '';
        };
      };

      "kasmVNC" = {
        onlySSL = true;
        serverName = "vnc-int.${baseName}";
        sslCertificate = config.age.secrets.loli-cer.path;
        sslCertificateKey = config.age.secrets.loli-priv.path;
        listen = [ vncHTTPS ];
        locations."/" = {
          proxyPass = "https://192.168.23.132:8444/";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;

            proxy_ssl_verify off;

            client_max_body_size 2G;

            error_page 497 https://$host:$server_port$request_uri;
          '';
        };
      };

      # Here is restriced to tailnet
      "store" = {
        onlySSL = true;
        serverName = "store.${baseName}";
        listen = [ tailnetHTTPS ];
        sslCertificate = config.age.secrets.loli-cer.path;
        sslCertificateKey = config.age.secrets.loli-priv.path;
        locations."/" = {
          proxyPass = "http://127.0.0.1:18080/";
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;

            proxy_http_version 1.1;
            proxy_read_timeout 3600s;
          '';
        };
      };

      "telegram" = {
        onlySSL = true;
        serverName = "tg.${baseName}";
        sslCertificate = config.age.secrets.loli-cer.path;
        sslCertificateKey = config.age.secrets.loli-priv.path;
        listen = [ tailnetHTTPS ];
        locations."/" = {
          proxyPass = "http://127.0.0.1:37514/";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;

            proxy_ssl_verify off;

            client_max_body_size 2G;

            error_page 497 https://$host:$server_port$request_uri;
          '';
        };
      };

      "zellij" = {
        serverName = "term.${baseName}";
        onlySSL = true;
        listen = [ tailnetHTTPS ];
        sslCertificate = config.age.secrets.loli-cer.path;
        sslCertificateKey = config.age.secrets.loli-priv.path;
        locations."= /meslo.ttf".extraConfig = ''alias "${meslo} Regular.ttf";'';
        locations."= /meslo-bold.ttf".extraConfig = ''alias "${meslo} Bold.ttf";'';
        locations."= /terminal-font.js".alias = terminalFont;
        locations."= /terminal-touch.css".alias = mobileSwitch;
        locations."/" = {
          proxyPass = "http://127.0.0.1:8082";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_set_header Accept-Encoding "";
            sub_filter '</head>' '<link rel="stylesheet" href="/terminal-touch.css"></head>';
            sub_filter '</body>' '<script type="module" src="/terminal-font.js"></script></body>';
            proxy_set_header Host $host;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_buffering off;
            proxy_read_timeout 3600s;
          '';
        };
      };
    };
  };
}
