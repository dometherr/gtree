# Bundled renderer dependencies

These are the unmodified, standalone browser distribution files from the npm packages below. They are packaged as local resources, with the upstream licenses and embedded third-party notices. Gtree builds and runs without Node, npm, or network access.

| Package | Version | File |
| --- | --- | --- |
| [markdown-it](https://www.npmjs.com/package/markdown-it/v/15.2.0) | 15.2.0 | `dist/browser/markdown-it.umd.min.js` |
| [Mermaid](https://www.npmjs.com/package/mermaid/v/13.0.0) | 13.0.0 | `dist/mermaid.min.js` |

npm package SHA-512 integrity values:

- markdown-it: `sha512-VNZbudCJJe79woBxhGjMtsUuJ3tyh+G7hG0HQRv5QpXx0CgoprqUuGsgeFPF5SjDe1IREN5OchFqx9YWVLk3NQ==`
- mermaid: `sha512-0Uk8PJOpT+swi1Pl+tuja0rpeBFNpC8KXNQwFqyBvggxR3ywmM6fA4JJDSJCTjFvPHSjlly7dsuedjHZR4GGIQ==`

To update, download pinned packages with `npm pack`, check their reported integrity and extract the listed distribution files and `LICENSE` from each tarball. Update `dependencies.json` with the exact versions and SHA-256 hashes of the extracted JavaScript files. Validate Markdown, Mermaid, the native app build and the local security scan before committing an update.
