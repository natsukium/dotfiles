{ inputs, ... }:
{
  flake.modules.homeManager.pi-coding-agent =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.programs.pi-coding-agent;

      jsonFormat = pkgs.formats.json { };

      # Merge sources for the mutable files installed by the activation
      # script below.
      settingsFile = jsonFormat.generate "pi-coding-agent-settings.json" config.programs.pi-coding-agent.settings;
      mcpFile = jsonFormat.generate "pi-coding-agent-mcp.json" { mcpServers = cfg.mcpServers; };

      mergeInto = target: source: ''
        target="${target}"
        mkdir -p "$(dirname "$target")"
        if [[ -e "$target" ]]; then
          jq -s '.[0] * .[1]' "$target" ${source} > "$target.tmp"
          mv "$target.tmp" "$target"
        else
          # cat, not cp: cp would inherit the store file's read-only mode.
          cat ${source} > "$target"
        fi
      '';

      piReviewSkillExtension = pkgs.replaceVars ./extensions/pi-review-skill.ts {
        piReviewSkill = config.my.programs.coding-agents.skills.pi-review;
      };
    in
    {
      options.my.programs.pi-coding-agent = {
        enable = lib.mkEnableOption "pi coding agent CLI";

        mcpServers = lib.mkOption {
          inherit (jsonFormat) type;
          default = { };
          description = "Entries merged into the `mcpServers` object of pi's user-level mcp.json.";
        };
      };

      config = lib.mkIf cfg.enable {
        # A review worker still needs project skills, so --no-skills is too
        # broad. pi-review is withheld from normal discovery and contributed by
        # an extension only to processes that are not review workers.
        my.programs.coding-agents.excludedSkills.pi-coding-agent = [ "pi-review" ];

        # jq runs in the activation script and is absent from its default PATH.
        home.extraActivationPath = [ pkgs.jq ];

        programs.pi-coding-agent = {
          enable = true;
          configDir = "${config.xdg.configHome}/pi/agent";
          # Not left to Home Manager's session variable: a caller that does not
          # inherit it silently falls back to ~/.pi/agent.
          package = pkgs.symlinkJoin {
            inherit (pkgs.pi-coding-agent) pname version meta;
            paths = [ pkgs.pi-coding-agent ];
            nativeBuildInputs = [ pkgs.makeBinaryWrapper ];
            postBuild = ''
              wrapProgram $out/bin/pi \
                --set-default PI_CODING_AGENT_DIR ${lib.escapeShellArg config.programs.pi-coding-agent.configDir}
            '';
          };
          context = ../common/AGENTS.md;
          settings = {
            defaultProvider = "openai-codex";
            defaultModel = "gpt-6-luna";
            enabledModels = [
              "openai-codex/gpt-6-luna"
              "openai-codex/gpt-6.1-sol"
              "openai-codex/gpt-6-astra"
              "opencode-go/muse-spark-1.3-contributor"
              "opencode-go/deepseek-v4.1-flash"
              "opencode-go/glm-5.3-flash"
            ];
          };
        };

        home.sessionVariables.PI_CODING_AGENT_DIR = lib.mkForce null;

        home.file = {
          # Reuse repo-local Claude skills in pi instead of maintaining parallel
          # .agents/skills copies.
          "${config.programs.pi-coding-agent.configDir}/extensions/claude-project-skills.ts".source =
            ./extensions/claude-project-skills.ts;
          "${config.programs.pi-coding-agent.configDir}/extensions/pi-review-skill.ts".source =
            piReviewSkillExtension;
          "${config.programs.pi-coding-agent.configDir}/extensions/otel-metrics.ts".source =
            ./extensions/otel-metrics.ts;
        };

        # pi's /settings and /mcp UIs write settings.json and mcp.json in
        # place, which fails on the read-only store symlink home.file would
        # install. pi has no include mechanism for either file, so each switch
        # deep-merges the Nix-declared keys over a mutable live copy instead;
        # UI-only values such as a server's enabled state survive.
        home.file."${config.programs.pi-coding-agent.configDir}/settings.json".enable = false;

        home.activation.pi-coding-agent-settings =
          inputs.home-manager.lib.hm.dag.entryAfter [ "linkGeneration" ]
            (
              mergeInto "${config.programs.pi-coding-agent.configDir}/settings.json" settingsFile
              + lib.optionalString (cfg.mcpServers != { }) (
                mergeInto "${config.programs.pi-coding-agent.configDir}/mcp.json" mcpFile
              )
            );
      };
    };
}
