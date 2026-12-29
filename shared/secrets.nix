let
  interplanetary = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDSh54pu9bAH8DFBKPtswFJzevCft+gHZStJQ0trYGoj sleroq@cum.army";
  interplanetaryStateKey = "age1whlw5p3mmw6vkxh69sx6y6h3j88xj98d908zn2uvyvphfja9n9jqg20g52";
  idk = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA9Y+/pLBhAfjo/qKZqn7rTl4X3MBMdOuwW4sYo9pNi0 cantundo@pm.me";
  idk2 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFmP6jhiag3zlSEVPemBEyXop/39WHGNnad53NH7LCtb";
  div = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKqaD8lUj2IoSXbd+ZngR3w+7rKxS7DU/3CPo4jd9SE9 root@shared";
  cumserver = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGNy4lHOvczy/vR4hf+uk6ciJGpkw5mqu3oC+9hTDbqf root@cumserver";
  ruRelay = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP0QRCneFJ8I6B5MLT5sXjomjB/E26jmUHxakhfiIwaX";
  slekek = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHSheOjGPPHgrmhQp1gFED80IC5V+W03Q4qBqnJyYqJh root@slekek";
  work = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEHHbpg1BNB38XjKohJvWrWoTfj5hOteC14JpDsBBx9M kolomiets@frankrg.com";
  commonPublicKeys = [
    interplanetary
    interplanetaryStateKey
    idk
    idk2
  ];
in
{
  "secrets/sing-box-outbounds.jsonc" = {
    publicKeys = commonPublicKeys;
  };
  "secrets/sing-box-subscription-main" = {
    publicKeys = commonPublicKeys;
  };
  "secrets/sing-box-subscription-cw" = {
    publicKeys = commonPublicKeys;
  };
  "secrets/work-vpn/ca.crt" = {
    publicKeys = commonPublicKeys;
  };
  "secrets/work-vpn/cert.crt" = {
    publicKeys = commonPublicKeys;
  };
  "secrets/work-vpn/private.key" = {
    publicKeys = commonPublicKeys;
  };
  "secrets/work-vpn/tls_auth.key" = {
    publicKeys = commonPublicKeys;
  };
  "secrets/dotfiles-git-crypt-key" = {
    publicKeys = commonPublicKeys ++ [
      cumserver
      div
    ];
  };
  "secrets/exa-env" = {
    publicKeys = commonPublicKeys ++ [
      cumserver
      div
      work
    ];
  };
  "secrets/metricsRemoteWritePassword" = {
    publicKeys = commonPublicKeys;
  };
  "secrets/metricsRemoteWriteCaddyAuth" = {
    publicKeys = commonPublicKeys ++ [ cumserver ];
  };
  "secrets/kopokaOtlpEnv" = {
    publicKeys = commonPublicKeys ++ [ div ];
  };
  "secrets/kopokaOtlpCaddyAuth" = {
    publicKeys = commonPublicKeys ++ [ cumserver ];
  };
  "secrets/divLokiPassword" = {
    publicKeys = commonPublicKeys ++ [ div ];
  };
  "secrets/divLokiCaddyAuth" = {
    publicKeys = commonPublicKeys ++ [ cumserver ];
  };
  "secrets/ruRelayMetricsPassword" = {
    publicKeys = commonPublicKeys ++ [ ruRelay ];
  };
  "secrets/ruRelayMetricsCaddyAuth" = {
    publicKeys = commonPublicKeys ++ [ cumserver ];
  };
  "secrets/cumcraftRepoPassword.age".publicKeys = [
    interplanetary
    interplanetaryStateKey
    slekek
  ];
  "secrets/cumcraftRestEnv.age".publicKeys = [
    interplanetary
    slekek
  ];
  "secrets/cumcraftHtpasswd.age".publicKeys = [
    interplanetary
    interplanetaryStateKey
  ];
  "secrets/cumcraftArchivePassword.age".publicKeys = [
    interplanetary
    interplanetaryStateKey
  ];
  "secrets/slekekMetricsPassword" = {
    publicKeys = commonPublicKeys ++ [ slekek ];
  };
  "secrets/slekekMetricsCaddyAuth" = {
    publicKeys = commonPublicKeys ++ [ cumserver ];
  };
  "secrets/cloudflared-div.json" = {
    publicKeys = commonPublicKeys ++ [ div ];
  };
}
