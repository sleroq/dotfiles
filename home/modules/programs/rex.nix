{
  lib,
  config,
  opts,
  ...
}:

{
  options.myHome.programs.rex.enable = lib.mkEnableOption "Rex configuration";

  config = lib.mkIf config.myHome.programs.rex.enable {
    xdg.configFile."rex/init.lua".source =
      config.lib.file.mkOutOfStoreSymlink "${opts.realConfigs}/rex/init.lua";
  };
}
