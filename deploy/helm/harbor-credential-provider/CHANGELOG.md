# Changelog

## [0.4.1](https://github.com/container-registry/harbor-workload-identity-federation/compare/chart-v0.4.0...chart-v0.4.1) (2026-12-14)


### Bug Fixes

* Stop the k3d install from crash-looping on a node without systemd ([#69](https://github.com/container-registry/harbor-workload-identity-federation/issues/69)) ([fa03f34](https://github.com/container-registry/harbor-workload-identity-federation/commit/fa03f34714c14941d2f68611fc9771cc7890a859))


### Documentation

* Configure Public Cluster Trusted Issuers By Issuer URL ([#73](https://github.com/container-registry/harbor-workload-identity-federation/issues/73)) ([2ae7a35](https://github.com/container-registry/harbor-workload-identity-federation/commit/2ae7a357698c6dd26c5c9ac75b741baaeacca206))
* Note the repo rename and how to fix a wrong Trusted Issuer audience ([#65](https://github.com/container-registry/harbor-workload-identity-federation/issues/65)) ([c2030bf](https://github.com/container-registry/harbor-workload-identity-federation/commit/c2030bf3c7961fadef023cf8b18186a5fc254877)), closes [#64](https://github.com/container-registry/harbor-workload-identity-federation/issues/64)
* Set the audience on the Trusted Issuer for Harbor 2.15.12 ([#62](https://github.com/container-registry/harbor-workload-identity-federation/issues/62)) ([ba55161](https://github.com/container-registry/harbor-workload-identity-federation/commit/ba55161dcffe6f24b1f0fedc501ba1f7523fc979)), closes [#61](https://github.com/container-registry/harbor-workload-identity-federation/issues/61)
* Use the current repo name in the token sample and fix the setup blocks ([#67](https://github.com/container-registry/harbor-workload-identity-federation/issues/67)) ([1b3c19d](https://github.com/container-registry/harbor-workload-identity-federation/commit/1b3c19d4042bf01fc40fc419e936eb6c8c1419cd)), closes [#66](https://github.com/container-registry/harbor-workload-identity-federation/issues/66)

## [0.4.0](https://github.com/container-registry/harbor-workload-identity-federation/compare/chart-v0.3.0...chart-v0.4.0) (2026-10-08)


### Features

* **installer:** Add sks profile for Exoscale SKS nodes ([9aa0af7](https://github.com/container-registry/harbor-workload-identity-federation/commit/9aa0af7e6af9fe18d10ea35de91a3af55cea54b2))
* **installer:** Add sks profile for Exoscale SKS nodes ([63b9402](https://github.com/container-registry/harbor-workload-identity-federation/commit/63b940207681a3668fd35f0f589e0c8424b57974))


### Bug Fixes

* **chart:** Install the v0.3.0 deployer by default ([e2f2361](https://github.com/container-registry/harbor-workload-identity-federation/commit/e2f23619cd4a57f83cb969f9be509eb51b1e98b4))

## [0.3.0](https://github.com/container-registry/harbor-workload-identity-federation/compare/chart-v0.2.2...chart-v0.3.0) (2026-09-29)


### Features

* Rename credential-provider-harbor to harbor-credential-provider ([#51](https://github.com/container-registry/harbor-workload-identity-federation/issues/51)) ([56a586c](https://github.com/container-registry/harbor-workload-identity-federation/commit/56a586cc9910b3ebbb35a7bb671ffa84e50c1295))


### Bug Fixes

* **chart:** Install the v0.2.0 deployer by default ([e5f8cdd](https://github.com/container-registry/harbor-workload-identity-federation/commit/e5f8cdde423978bbfe2f7d7fd580b7a0a2ea7ab2))

## [0.2.2](https://github.com/container-registry/harbor-workload-identity-federation/compare/chart-v0.2.1...chart-v0.2.2) (2026-09-25)


### Bug Fixes

* **chart:** Install the v0.1.3 deployer by default ([3739e51](https://github.com/container-registry/harbor-workload-identity-federation/commit/3739e5104a4dc1932752edd7b4333956ccfd3c50))

## [0.2.1](https://github.com/container-registry/harbor-workload-identity-federation/compare/chart-v0.2.0...chart-v0.2.1) (2026-09-25)


### Bug Fixes

* **chart:** Install the v0.1.2 deployer by default ([e107e1d](https://github.com/container-registry/harbor-workload-identity-federation/commit/e107e1dd578593131797364e71effe37f4c0c4de))
* **chart:** Publish a chart whose default image is the released one ([#37](https://github.com/container-registry/harbor-workload-identity-federation/issues/37)) ([9a5e3b0](https://github.com/container-registry/harbor-workload-identity-federation/commit/9a5e3b00eac847b78aa50b26e19becde7a4fcfd8))

## [0.2.0](https://github.com/container-registry/harbor-workload-identity-federation/compare/chart-v0.1.1...chart-v0.2.0) (2026-09-25)


### Features

* **installer:** Wire kubelet on AKS, RKE2, and MicroK8s ([#18](https://github.com/container-registry/harbor-workload-identity-federation/issues/18)) ([7295be7](https://github.com/container-registry/harbor-workload-identity-federation/commit/7295be7ee2946b1b14ceae219e508ccfb41ab7b8))


### Bug Fixes

* Add optional kind kubelet override ([57d5727](https://github.com/container-registry/harbor-workload-identity-federation/commit/57d5727cec73c5da2081ed8266de077fbcb0165f))
* Align Helm app version with deployer tag ([ca81686](https://github.com/container-registry/harbor-workload-identity-federation/commit/ca81686d32f3f68cda991b51f69274ec40d150e1)), closes [#5](https://github.com/container-registry/harbor-workload-identity-federation/issues/5)
* **chart:** Harden the DaemonSet and validate values at install time ([#14](https://github.com/container-registry/harbor-workload-identity-federation/issues/14)) ([e5945d1](https://github.com/container-registry/harbor-workload-identity-federation/commit/e5945d195694658c04ef0d9f19af858822d92160))
* **release:** Bump the chart's appVersion, not its version ([#30](https://github.com/container-registry/harbor-workload-identity-federation/issues/30)) ([9dd058b](https://github.com/container-registry/harbor-workload-identity-federation/commit/9dd058b9b0e00a67dd6bb740878269e8885c6927))
* Restart the right rke2 unit, and stop asking for --api-audiences ([#27](https://github.com/container-registry/harbor-workload-identity-federation/issues/27)) ([784be99](https://github.com/container-registry/harbor-workload-identity-federation/commit/784be99b4d5fee98fee808b56008f9d0888fa6de))
* Use SemVer app version in Helm chart ([#8](https://github.com/container-registry/harbor-workload-identity-federation/issues/8)) ([9746e82](https://github.com/container-registry/harbor-workload-identity-federation/commit/9746e8206d12988cc7cca8db3db237f8a3926429))


### Documentation

* Call the Harbor side Trusted Issuers ([#16](https://github.com/container-registry/harbor-workload-identity-federation/issues/16)) ([14cd8c8](https://github.com/container-registry/harbor-workload-identity-federation/commit/14cd8c89b97e56f99693e1de858ec131bfb2cc24))
* Rename Workload Identity Federation to Federated Robot Accounts ([#10](https://github.com/container-registry/harbor-workload-identity-federation/issues/10)) ([8c8c995](https://github.com/container-registry/harbor-workload-identity-federation/commit/8c8c995e4306e3f888b699cada4fefd5a7615839))
