# Self-test root for actions/tofu: no provider and no backend, so plan and apply need no credentials.
variable "message" {
  type = string
}

variable "secret" {
  type      = string
  sensitive = true
  default   = "unset"
}

resource "terraform_data" "self_test" {
  input = var.message
}

output "message" {
  value = terraform_data.self_test.output
}
