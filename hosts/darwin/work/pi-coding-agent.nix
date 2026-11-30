{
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
