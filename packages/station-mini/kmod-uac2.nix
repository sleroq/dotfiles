{
  stdenv,
  pkgsCross,
  fetchFromGitHub,
  fetchurl,
  bc,
  bison,
  diffutils,
  flex,
  gnused,
  openssl,
  patch,
  perl,
  pkg-config,
}:
let
  crossCC = pkgsCross.aarch64-multiplatform.stdenv.cc;
  crossPrefix = "${crossCC.targetPrefix}";

  amlKernel = fetchFromGitHub {
    owner = "khadas";
    repo = "linux";
    rev = "656a3fa29d2b03eefe6e61278ed694344f76a18a";
    sha256 = "0mq7d0cbj3j4s3360y004bn6h5l0lw3kvda3amx2k4mfk1fsxqy4";
  };

  linux4940 = fetchurl {
    url = "https://cdn.kernel.org/pub/linux/kernel/v4.x/linux-4.9.40.tar.xz";
    sha256 = "16rdcvqkgb8hfzkkzbkhznnab22z43prm56jbrxnqr9acprnfmq2";
  };

  linux4968 = fetchurl {
    url = "https://cdn.kernel.org/pub/linux/kernel/v4.x/linux-4.9.68.tar.xz";
    sha256 = "0462cs1n04mw3df216q4qqxjgrhn76rdrnsdnf8myiccgmin0zyv";
  };
in
stdenv.mkDerivation {
  pname = "station-mini-kmod-uac2";
  version = "4.9.68";

  dontUnpack = true;
  dontConfigure = true;

  nativeBuildInputs = [
    crossCC
    bc
    bison
    diffutils
    flex
    gnused
    openssl.dev
    patch
    perl
    pkg-config
  ];

  buildPhase = ''
    runHook preBuild

    cp -r ${amlKernel} aml-4.9
    chmod -R u+w aml-4.9

    tar -xf ${linux4940}
    tar -xf ${linux4968}

    : > stable-40-68.diff
    for p in include arch/arm64/include drivers/usb/gadget sound/core drivers/usb/core; do
      diff -urN "linux-4.9.40/$p" "linux-4.9.68/$p" >> stable-40-68.diff || true
    done
    sed -i 's|^--- linux-4.9.40/|--- a/|; s|^+++ linux-4.9.68/|+++ b/|' stable-40-68.diff

    cd aml-4.9
    patch -p1 -N -s < ../stable-40-68.diff || true
    patch -p1 -N < ${./patches/yandex-axg.patch}
    : > .scmversion

    install -m644 ${./kernel-config} .config
    printf '\nCONFIG_AMLOGIC_PAGE_TRACE=y\n' >> .config

    export ARCH=arm64
    export CROSS_COMPILE=${crossPrefix}
    export KBUILD_BUILD_TIMESTAMP="1970-01-01"
    export KBUILD_BUILD_USER="nix"
    export KBUILD_BUILD_HOST="nix"

    make olddefconfig
    make -j"$NIX_BUILD_CORES" HOSTCFLAGS="-fcommon -Wno-error" modules_prepare
    grep -q '"4.9.y"' include/generated/utsrelease.h

    KCFLAGS="-Wno-error -fno-stack-protector -Wno-address-of-packed-member -Wno-array-bounds -Wno-stringop-overflow -Wno-format-truncation -Wno-attribute-alias -Wno-missing-attributes"
    make -j"$NIX_BUILD_CORES" \
      HOSTCFLAGS="-fcommon -Wno-error" \
      KCFLAGS="$KCFLAGS" \
      CONFIG_USB_F_UAC2=m \
      M=drivers/usb/gadget/function \
      modules

    ${crossPrefix}strip --strip-debug \
      -o ../usb_f_uac2.ko \
      drivers/usb/gadget/function/usb_f_uac2.ko

    # Safety audit: Yandex 4.9.68 shifts struct task_struct offsets; reject any current-> (sp_el0) access.
    if ${crossPrefix}objdump -d ../usb_f_uac2.ko | grep -qi sp_el0; then
      echo "ERROR: usb_f_uac2.ko references sp_el0 (current->), unsafe on Yandex 4.9.68" >&2
      exit 1
    fi

    # Verify exact vermagic expected by the stock kernel.
    strings ../usb_f_uac2.ko | grep -qx 'vermagic=4.9.y SMP preempt mod_unload aarch64'

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 ../usb_f_uac2.ko "$out/lib/modules/usb_f_uac2.ko"
    runHook postInstall
  '';
}
