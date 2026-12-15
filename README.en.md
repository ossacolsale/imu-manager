# IMU Manager

[Leggi il README in italiano](README.md) · [Official project page](https://www.giancarlomangiagli.it/en/imu-manager.html) · [Download the latest release](https://github.com/ossacolsale/imu-manager/releases/latest)

IMU Manager is free, open-source desktop software for managing taxpayers and family property holdings over time, calculating IMU (Italian municipal property tax), handling late payments, and preparing F24 payment forms. It runs on 64-bit Windows and Linux, supports the 2025 and 2026 tax years, and stores your records locally. The project is distributed under the [MIT License](LICENSE).

The app interface is in Italian. The tax calculations cover Italy’s IMU under the conditions documented in the [tax coverage guide](docs/COVERAGE.md).

## What it does

| Feature | What you can do |
| --- | --- |
| Property records | Organize taxpayers, family groups, buildings and land across Italian municipalities. Track joint ownership, shares, property rights and cadastral income (`rendita catastale`). |
| Changes over time | Record sales, gifts or inheritances with known shares across several properties in one operation. Keep dated records of changes to the main residence (`abitazione principale`), its appurtenances, leases, loans for use (`comodati`) and cadastral details. |
| IMU calculation | Calculate the advance instalment (`acconto`), final balance (`saldo`) and annual tax by taxpayer and municipality. Review the periods, taxable amounts, deductions, rounding and sources. |
| Municipal rates and relief | Retrieve available official documents from the Italian Ministry of Economy and Finance (MEF). Add missing information with a reference to the source document. Unverified cases can require further information or remain limited to simulation. |
| Payments and late settlement | Record payments and receipts, reconcile the advance payment with the final balance, and calculate the outstanding tax, reduced penalty and interest for eligible late payments (`ravvedimento operoso`). |
| F24 payment forms | Generate the simplified payment form (`modello F24`) as a PDF, copy payment lines, or export F24A0 files for the Italian Revenue Agency’s File Internet service. An experimental F24Q QR page and batch exports are also available. |
| Local archive and backups | Choose where to store the archive and back up your records, payment history, documents, cached MEF sources and installed rule packages. |
| Tax rule updates | Download or import signed official rule packages. Version 0.6.0 includes package v3 for 2025 and 2026. |
| Assisted contributions | Report missing municipal information, copy a prompt for an AI assistant using public information, or validate a JSON contribution with synthetic cases for use in simulations. |

For example, you can calculate each sibling’s share of IMU on inherited properties in different municipalities, record a mid-year change of main residence and its garage, or work out what remains payable after a partial advance payment.

[Feature guide in Italian](docs/FEATURES.md) · [Tax coverage and sources in Italian](docs/COVERAGE.md)

## Download and install

Use the [GitHub downloads page](https://github.com/ossacolsale/imu-manager/releases/latest).

- **Windows:** run `imu-manager-windows-x64-setup.exe` or extract the portable ZIP and open `imu_manager.exe`.
- **Debian 12 and compatible derivatives:** install `imu-manager-linux-x64.deb` with your package manager.
- **Other compatible Linux distributions:** run `sh imu-manager-linux-x64.run` or extract the portable `.tar.gz` and start `./imu_manager`. Linux requires GTK 3 and libsecret.

Use the accompanying `.sha256` files to check your download. For build instructions and tests, see the [Italian README](README.md#sviluppo-e-test).

## Official rules and contributions

Requests to the MEF use the municipality’s cadastral code and the tax year. The [fiscal-rules branch](https://github.com/ossacolsale/imu-manager/tree/fiscal-rules) contains the [signed official package](https://raw.githubusercontent.com/ossacolsale/imu-manager/refs/heads/fiscal-rules/latest.json), proposals and contributions. Contributions are available for simulation and require a separate review and signature before becoming official. [Contribution guide](CONTRIBUTING.md) · [Municipal rule specification](docs/MUNICIPAL-SCHEMA.md) · [regole-imu@giancarlomangiagli.it](mailto:regole-imu@giancarlomangiagli.it)

Third-party materials retain their own licences. [Project licence](LICENSE) · [Attributions](docs/F24-ATTRIBUTION.md)
