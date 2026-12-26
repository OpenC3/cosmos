## OpenC3 COSMOS Ontologies Plugin

[Documentation](https://docs.openc3.com/docs/configuration/ontology)

This plugin defines the standard COSMOS ontologies. COSMOS installs it by default. Each one is in its own folder under [ontologies](ontologies).

It also has the Dashboards panels for `BATTERY` and `GAMEPAD`, in [src](src). `rake build` needs them built first with `pnpm build`, which writes them to `tools/panels`. The other ontologies get a panel which Dashboards makes from their definition.

The COSMOS development team approves changes to these ontologies. Changes which existing targets don't meet, such as a new required item, need a new major version. Versions below 1.0 are drafts and can change in any release.

## Contributing

We encourage you to contribute to OpenC3 COSMOS!

Contributing is easy.

1. Fork the project
2. Create a feature branch
3. Make your changes
4. Submit a pull request

Before any contributions can be incorporated we do require all contributors to agree to a Contributor License Agreement

This protects both you and us and you retain full rights to any code you write.

## License

This OpenC3 COSMOS plugin is released under the OpenC3 Builder License. See [LICENSE.md](LICENSE.md)
