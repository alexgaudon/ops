# Keep private access for tailnet members.
resource "tailscale_acl" "acl" {
  overwrite_existing_content = true

  acl = <<-EOT
    {
      "acls": [
        {"action": "accept", "src": ["autogroup:member"], "dst": ["*:*"]},
      ],

      "ssh": [
        {"action": "check", "src": ["autogroup:member"], "dst": ["autogroup:self"], "users": ["autogroup:nonroot", "root"]},
      ],
    }
  EOT
}
