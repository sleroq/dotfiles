{
  nixpkgs.overlays = [
    (_final: prev: {
      coturn =
        let
          version = "4.19.2";
        in
        prev.coturn.overrideAttrs {
          inherit version;
          src = prev.fetchFromGitHub {
            owner = "coturn";
            repo = "coturn";
            tag = version;
            hash = "sha256-C6/E/fl86vKBySd2ne5NJAst7OZf7lLx3J7PdzqQTrs=";
          };
        };
    })
  ];
}
