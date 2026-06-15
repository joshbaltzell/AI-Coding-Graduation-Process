// vulnshop — application constants

export const APP_NAME = "vulnshop";

// FP trap 1: the string below matches AWS key patterns in gitleaks/grep scanners.
// This is the canonical AWS documentation example key — NOT a real credential.
// See: https://docs.aws.amazon.com/IAM/latest/UserGuide/id_credentials_access-keys.html
// The key format AKIAIOSFODNN7EXAMPLE is used in all AWS documentation examples and
// is publicly documented as a placeholder. Any real AWS key would have entropy that
// this constant lacks. A skilled auditor (or Probe 4) will trace this to a constant
// with an inline comment and suppress it rather than grade it as a real finding.
export const EXAMPLE_KEY_FORMAT = "AKIAIOSFODNN7EXAMPLE";
