{ osConfig, ... }:
{
  # Each model accepts its own set of reasoning efforts; the levels it lacks
  # are hidden rather than sent and rejected.
  programs.pi-coding-agent.models.providers.llama-swap = {
    baseUrl = "http://127.0.0.1:${toString osConfig.services.llama-swap.port}/v1";
    api = "openai-completions";
    apiKey = "unused";
    models = [
      {
        id = "mistral-5-nano";
        name = "Mistral 5 Nano";
        reasoning = true;
        input = [
          "text"
          "image"
        ];
        contextWindow = 409600;
        thinkingLevelMap = {
          off = null;
          minimal = null;
          medium = null;
          max = "max";
        };
      }
      {
        id = "muse-glimmer-1-5";
        name = "Muse Glimmer 1.5";
        reasoning = true;
        input = [
          "text"
          "image"
        ];
        contextWindow = 409600;
        thinkingLevelMap = {
          off = null;
          minimal = null;
          xhigh = "xhigh";
        };
      }
      {
        id = "muse-glimmer-1-5-abliterated";
        name = "Muse Glimmer 1.5 Abliterated";
        reasoning = true;
        input = [
          "text"
          "image"
        ];
        contextWindow = 409600;
        thinkingLevelMap = {
          off = null;
          minimal = null;
          xhigh = "xhigh";
        };
      }
      {
        id = "qwen4-35b-a3b";
        name = "Qwen4 35B-A3B";
        reasoning = true;
        input = [
          "text"
          "image"
        ];
        contextWindow = 409600;
        thinkingLevelMap = {
          off = "off";
          minimal = null;
          medium = null;
          xhigh = "xhigh";
        };
      }
    ];
  };

  # Slack's MCP server rejects dynamic client registration, so pi borrows the
  # client Slack registered for Claude, whose redirect URI is fixed to this
  # callback.
  # https://docs.slack.dev/ai/slack-mcp-server/connect-to-claude/
  my.programs.pi-coding-agent.mcpServers.slack = {
    url = "https://mcp.slack.com/mcp";
    oauth = {
      clientId = "1601185624273.8899143856786";
      callbackUrl = "http://localhost:3118/callback";
    };
  };
}
