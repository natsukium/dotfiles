{ ... }:
{
  perSystem =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      terraform' = pkgs.terraform.withPlugins (p: [
        p.carlpett_sops
        p.cloudflare_cloudflare
        p.hashicorp_aws
        p.hashicorp_external
        p.hashicorp_null
        p.integrations_github
        p.oracle_oci
      ]);
    in
    {
      devShells = {
        default = pkgs.mkShell {
          packages = with pkgs; [
            (callPackage ../../pkgs/sops { })
            age
            age-plugin-yubikey
            aws-vault
            nix-fast-build
            ssh-to-age
            terraform'
            gettext
            po4a
          ];
          shellHook =
            config.pre-commit.installationScript
            + config.mcp-servers.shellHook
            + ''
              if ${lib.getExe pkgs.rbw} unlocked >/dev/null 2>&1; then
                export MCP_GRAFANA_TOKEN="$(${lib.getExe pkgs.rbw} get mcp-grafana)"
              fi

              echo "Syncing AGENTS.md..."
              make AGENTS.md >/dev/null 2>&1 || echo "Warning: Failed to generate AGENTS.md"
            '';
        };

        terraform = pkgs.mkShell {
          packages = [ terraform' ];
        };
      };

      checks.devShell = config.devShells.default;
    };
}
