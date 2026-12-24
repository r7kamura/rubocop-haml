# rubocop-haml

A [RuboCop](https://github.com/rubocop/rubocop) plugin for linting and autocorrecting Ruby code embedded in [Haml](https://github.com/haml/haml) templates.

## Installation

Install the gem and add to the application's Gemfile by executing:

```
bundle add rubocop-haml
```

If bundler is not being used to manage dependencies, install the gem by executing:

```
gem install rubocop-haml
```

## Usage

Add `rubocop-haml` to `plugins` in your `.rubocop.yml`.

```yaml
plugins:
  - rubocop-haml
```

RuboCop now inspects Ruby code embedded in Haml templates. Here is a Rails view in `app/views/posts/index.html.haml`.

```haml
- @posts.each do |post|
  = link_to post.title, post, :class => "title"
```

```console
$ bundle exec rubocop app/views/posts/index.html.haml
Inspecting 1 file
C

Offenses:

app/views/posts/index.html.haml:2:31: C: [Correctable] Style/HashSyntax: Use the new Ruby 1.9 hash syntax.
  = link_to post.title, post, :class => "title"
                              ^^^^^^^^^
app/views/posts/index.html.haml:2:41: C: [Correctable] Style/StringLiterals: Prefer single-quoted strings when you don't need string interpolation or special symbols.
  = link_to post.title, post, :class => "title"
                                        ^^^^^^^

1 file inspected, 2 offenses detected, 2 offenses autocorrectable
```

Run `bundle exec rubocop -a app/views/posts/index.html.haml` to correct both offenses.

```haml
- @posts.each do |post|
  = link_to post.title, post, class: 'title'
```

### Disabling cops

Write RuboCop directives in Haml comments (`-# ...`), or in Ruby comments at the end of a line.

At the end of a line:

```haml
= link_to "Home", root_path # rubocop:disable Style/StringLiterals
```

For the next statement (RuboCop 1.90 or later):

```haml
-# rubocop:disable-next Style/StringLiterals
= link_to "Home", root_path
```

For a range of lines:

```haml
-# rubocop:disable Style/StringLiterals
= link_to "Home", root_path
= link_to "About", about_path
-# rubocop:enable Style/StringLiterals
```

## Related projects

- [rubocop-erb](https://github.com/r7kamura/rubocop-erb)
- [rubocop-slim](https://github.com/r7kamura/rubocop-slim)
