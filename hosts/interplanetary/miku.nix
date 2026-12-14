{
  config,
  inputs,
  lib,
  ...
}:
let
  envFile = ./secrets/mikuAssistantEnv;
in
{
  imports = [ inputs.miku-assistant.nixosModules.default ];

  config = lib.mkIf (builtins.pathExists envFile) {
    age.secrets.mikuAssistantEnv.file = envFile;

    services.miku-assistant = {
      enable = true;
      environmentFile = config.age.secrets.mikuAssistantEnv.path;
    };

    services.miku-voice-sidecar.enable = true;
  };
}
