# rouge-carve

rouge-carve adds Carve 0.2 syntax highlighting for `.crv` files to Ruby projects using Rouge. It registers the `carve` and `crv` lexer names; see the [Carve documentation](https://markup-carve.github.io/carve/) for the language syntax.

## Install

```sh
gem install rouge-carve
```

Requires Ruby 2.7 or later and Rouge 3.30 or later, below 6.0.

## Usage

```ruby
require 'rouge-carve'
Rouge::Lexer.find('carve')
```

## Documentation

- [Carve documentation](https://markup-carve.github.io/carve/)
- [Documentation index](docs/README.md)
- [Guide](docs/guide.md)
- [Development](docs/development.md)

## License

[MIT](LICENSE)
