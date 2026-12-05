---
title: "Extending JGen"
eyebrow: "Authoring blueprints"
permalink: /extensions/
summary: "Template engines, language packs and path tags: what each one is for, where it acts in the generation pipeline, how to write, package, install, require and test one, and how the jgen-extension blueprint generates a working jar of any of the three."
---

<span class="pill">2.5.1</span>

JGen started as a generator for Chenile's Java services, but its engine doesn't care what it generates. Three
**extension points** let you take it elsewhere without forking it. Each is a small Java interface; an extension is a
jar that implements one or more of them.

| Kind | Its job | Acts on | Built in |
| --- | --- | --- | --- |
| **Template engine** | a template language, chosen by file extension | the **contents** of template files | `mustache` (`.mustache`); `pebble` (`.peb`) ships with JGen |
| **Language pack** | knowledge of a target language: validation rules for its names, and template helpers | **inputs** and **helpers** | `python`, `node` |
| **Path tag** | a rule for file and folder **names** | the generated **tree** | `filelist`, `placeholder`, `dot`, `conditional` |

## How extensions take part in a generation

{% include extensions-schematic.html %}

Each kind acts at a different point of the [generation pipeline](/pipeline/):

| Pipeline step | Template engines | Language packs | Path tags |
| --- | --- | --- | --- |
| **JGen starts** (`Extensions.discover`) | found; file extension must be unique | found; rule and helper names must be unique | found; sorted by `order` |
| **Blueprint loads** (`Registry`) | `requires` checked | `requires` checked; `"validation"` rule names resolved | `requires` checked |
| **Inputs validated** | | rules check input values | |
| **Hooks and helpers** (`lambda-loader`, scripts) | expose helpers in their own idiom | helpers added to Mustache, engines and `jgen.*` | |
| **Templates rendered** (`file-template-executor`) | render the files they claim | (their helpers are called from templates) | |
| **Names rewritten** (`path-tag-processor`) | | | one pass per tag, in order |
| **Generation record** (`provenance-writer`) | recorded if they rendered a file | recorded if a rule of theirs is used | always recorded |

Extensions are installed once and every blueprint can use them. That is the difference from
[hooks](/scripting/), which belong to one blueprint. Reach for an extension when the same capability is useful to
several blueprints: a template language your team prefers, the naming rules of a target platform, or a naming
convention for files.

`jgen --extensions` lists what is installed.

{% raw %}

## Start from a generated skeleton

<span class="pill">2.5.4</span>

The `jgen-extension` blueprint generates `jgen-ext-<name>`, a jar of extensions that exposes no blueprint. Choose
any of these (at least one; the path tag is chosen by default):

| Input | Generates |
| --- | --- |
| `pathTag` (default `y`) | `<Name>KebabTag`: `++key++` in a file or folder name becomes the kebab-case value of the input `key` |
| `languagePack` | `<Name>Pack`: a `<NAME>_LABEL` validation rule and a `<name>Label` helper |
| `templateEngine` | `<Name>TemplateEngine`: renders `*.<name>` files, replacing <code>${key}</code> and <code>${key&#124;helper}</code> |

For each one you also get:
- its class, in the `<com>.<company>.<org>.<name>` package from your configuration;
- its services file under `src/main/resources/META-INF/services/`;
- a use in the **test-only sample blueprint** `<name>-sample` (in `src/test/resources`, so it never ships): an entry
  in its `requires`, plus `++projectName++.md` for the tag, a `label` input with the rule and a helper call in its
  README for the pack, and `NOTES.md.<name>` for the engine;
- a test that generates a project with the sample blueprint and checks the extension worked.

For an extension named `demo`, with just the path tag:

```bash
jgen -g jgen-extension -o demo-input      # set extensionName to demo in demo-input/input-file.json
jgen -f demo-input/input-file.json
cd output/jgen-ext-demo && mvn test       # the tests load the extension the way JGen does
mvn package && cp target/jgen-ext-demo-*.jar ~/.jgen/blueprints/ && jgen --extensions
```

The layout questions are the same as for `jgen-blueprint`: `buildInJgen` (a module of chenile-gen/jgen, like
`jgen-ext-pebble`, or a self-contained project), then `standaloneRepo`, `groupId` and `extensionVersion`. Names are
derived from the extension name, because extension names are global: `demo-kebab` (tag), `demo` (pack, with rule
`DEMO_LABEL` and helper `demoLabel`) and `demo-subst` (engine, for `.demo` files). The examples below are those
generated classes.

## Writing a path tag

A path tag rewrites names in the generated tree after every template has been rendered. Use one for a naming
convention that the four built-in tags can't express.

```java
public interface PathTag {                                   // org.chenile.jgen.template.tags
    String name();                                           // unique across all extensions, e.g. "demo-kebab"
    int order();                                             // lower runs first; see the table below
    default boolean depthFirst() { return true; }            // visit a folder after its contents (true) or before
    boolean matches(String name);                            // cheap check on one file or folder name
    void process(File file, TemplateContext context) throws Exception;   // rename, split, move or delete it
}
```

JGen walks the generated tree once per tag. For each file and folder whose name the tag `matches`, it calls
`process`. Choose `order` relative to the built-ins:

| Order | Tag | Marker |
| --- | --- | --- |
| 100 | `filelist` | `name.filelist` is split into several files |
| 200 | `placeholder` | `__key__` becomes the input value |
| 300 | `dot` | `_DoT_` becomes `.` |
| 400 | `conditional` | `%%key=value%%` is kept or dropped |

An order of 250 runs after placeholders have been replaced and before dots. `context.map` holds every input and
derived value. Tags never see child-blueprint markers (`%{{…}}`), which belong to the blueprint expander.

```java
public class DemoKebabTag implements PathTag {
    private static final Pattern KEY = Pattern.compile("\\+\\+([A-Za-z0-9_]+)\\+\\+");

    @Override public String name() { return "demo-kebab"; }
    @Override public int order() { return 250; }
    @Override public boolean matches(String name) { return name.contains("++"); }

    @Override
    public void process(File file, TemplateContext context) {
        Function<String, String> kebabCase = Extensions.helpers().get("kebabCase");
        Matcher matcher = KEY.matcher(file.getName());
        StringBuilder newName = new StringBuilder();
        while (matcher.find()) {
            Object value = context.map.get(matcher.group(1));
            if (value == null)
                throw new IllegalArgumentException("No input named " + matcher.group(1) + " for " + file);
            matcher.appendReplacement(newName, Matcher.quoteReplacement(kebabCase.apply(value.toString())));
        }
        matcher.appendTail(newName);
        File target = new File(file.getParentFile(), newName.toString());
        if (target.exists())
            throw new IllegalStateException("Cannot rename " + file + " to " + target.getName() + ": it already exists");
        if (!file.renameTo(target))
            throw new IllegalStateException("Cannot rename " + file + " to " + target.getName());
    }
}
```

In a template folder, `__projectName__/++projectName++.md` with `projectName = orderDesk` becomes
`orderDesk/order-desk.md`. Fail loudly rather than overwrite a file or skip a marker: a silent tag produces a
project that looks right and isn't.

## Writing a language pack

A language pack teaches JGen about a target language or platform. It supplies two things, both optional.

- **Validation rules.** Blueprints name a rule in an input field's `"validation"`, exactly like the built-in rules.
  It is checked in the CLI, the portal and `-f` input files.
- **Template helpers.** Functions from text to text that every template engine and script can call.

```java
public interface LanguagePack {                              // org.chenile.jgen.ext
    String name();                                           // unique, e.g. "demo"
    default List<ValidationRule> rules() { return List.of(); }
    default Map<String, Function<String, String>> helpers() { return Map.of(); }
}

public interface ValidationRule {                            // org.chenile.jgen.ext
    String name();                                           // UPPER_SNAKE, e.g. "DEMO_LABEL"
    String description();                                    // shown in error messages
    boolean isValid(String value);
    static ValidationRule of(String name, String description, String regex, Predicate<String> extra) { … }
}
```

```java
public class DemoPack implements LanguagePack {
    @Override public String name() { return "demo"; }

    @Override
    public List<ValidationRule> rules() {
        return List.of(ValidationRule.of("DEMO_LABEL",
                "a label: lowercase letters, digits and -, starting with a letter, at most 63 characters (e.g. order-desk)",
                "[a-z]([a-z0-9-]{0,61}[a-z0-9])?", null));
    }

    @Override
    public Map<String, Function<String, String>> helpers() {
        return Map.of("demoLabel", DemoPack::label);       // "Order Desk" → order-desk
    }

    static String label(String name) {
        String label = Extensions.helpers().get("kebabCase").apply(name).replaceAll("[^a-z0-9-]", "");
        if (label.length() > 63) label = label.substring(0, 63);
        return label.replaceAll("^-+|-+$", "");
    }
}
```

Use them from a blueprint:

```json
{ "name": "label", "type": "STRING", "validation": "DEMO_LABEL", "defaultValue": "my-project" }
```

| Where | Calling the `demoLabel` helper |
| --- | --- |
| Mustache | `{{#demoLabel}}{{projectName}}{{/demoLabel}}` |
| Pebble | <code>{{ projectName &#124; demoLabel }}</code> |
| JavaScript hooks | `jgen.helper("demoLabel", inputs.projectName)` |

The built-in packs show the range: `python` has `PYTHON_MODULE`, `PYTHON_PACKAGE` and `PYPI_PROJECT`, and `node` has
`NPM_PACKAGE` and `JS_IDENTIFIER`. Every engine also gets the core helpers: `capitalize`, `uncapitalize`,
`camelCase`, `pascalCase`, `snakeCase`, `upperSnakeCase` and `kebabCase`. A rule that no installed pack defines fails
the blueprint as soon as it loads, not when someone first uses it.

## Writing a template engine

A template engine adds a template language. The render step gives each template file to the engine that claims its
extension (the longest match wins), writes the result without that extension, and copies files no engine claims.

```java
public interface TemplateEngine {                            // org.chenile.jgen.ext
    String name();                                           // unique, e.g. "demo-subst"
    String extension();                                      // with its dot, unique among engines, e.g. ".demo"
    void render(Reader template, String templateName, Map<String, Object> data, Writer out) throws Exception;
}
```

The contract every engine should keep:

- **No escaping.** JGen writes code and configuration, not HTML.
- **A missing value renders empty,** as in Mustache.
- **Helpers are exposed** in the engine's own idiom: Pebble makes every helper a filter.
- **Errors name the file:** `templateName` is the template's path.
- **Self-contained templates:** an engine sees one template at a time, so include and inheritance aren't supported.

The generated sample has no dependencies. It replaces `${key}` and `${key|helper}`:

```java
public class DemoTemplateEngine implements TemplateEngine {
    private static final Pattern VARIABLE = Pattern.compile("\\$\\{([A-Za-z0-9_]+)(?:\\|([A-Za-z0-9_]+))?\\}");

    @Override public String name() { return "demo-subst"; }
    @Override public String extension() { return ".demo"; }

    @Override
    public void render(Reader template, String templateName, Map<String, Object> data, Writer out) throws Exception {
        StringBuilder text = new StringBuilder();
        char[] buffer = new char[8192];
        for (int n; (n = template.read(buffer)) > 0; ) text.append(buffer, 0, n);
        Matcher matcher = VARIABLE.matcher(text);
        StringBuilder result = new StringBuilder();
        while (matcher.find()) {
            Object value = data.get(matcher.group(1));
            String rendered = value == null ? "" : value.toString();
            if (matcher.group(2) != null) {
                Function<String, String> helper = Extensions.helpers().get(matcher.group(2));
                if (helper == null)
                    throw new IllegalArgumentException("Unknown template helper " + matcher.group(2) + " in " + templateName);
                rendered = helper.apply(rendered);
            }
            matcher.appendReplacement(result, Matcher.quoteReplacement(rendered));
        }
        matcher.appendTail(result);
        out.write(result.toString());
        out.flush();
    }
}
```

A real template language wraps its library in `render`. The sketch below, not part of JGen, shows FreeMarker with
the helpers as methods (`${demoLabel(projectName)}`):

```java
public class FreemarkerEngine implements TemplateEngine {
    private final Configuration config = new Configuration(Configuration.VERSION_2_3_33);

    @Override public String name() { return "freemarker"; }
    @Override public String extension() { return ".ftl"; }

    @Override
    public void render(Reader template, String templateName, Map<String, Object> data, Writer out) throws Exception {
        Map<String, Object> model = new HashMap<>(data);
        Extensions.helpers().forEach((name, helper) ->
                model.putIfAbsent(name, (TemplateMethodModelEx) args -> helper.apply(args.get(0).toString())));
        new Template(templateName, template, config).process(model, out);
        out.flush();
    }
}
```

`jgen-ext-pebble` in chenile-gen is the complete, shipped example.

## Packaging and installing

An extension is an ordinary jar.

1. **Depend on `org.chenile.jgen:jgen-base` with `provided` scope,** at the version of the JGen it will run in.
   JGen supplies it at run time.
2. **List each implementation** in the services file for its kind, one fully qualified class name per line:

   ```text
   src/main/resources/META-INF/services/org.chenile.jgen.ext.TemplateEngine
   src/main/resources/META-INF/services/org.chenile.jgen.ext.LanguagePack
   src/main/resources/META-INF/services/org.chenile.jgen.template.tags.PathTag
   ```

3. **Add an `Implementation-Version`** to the jar manifest, so blueprints can ask for a minimum version:

   ```xml
   <plugin>
     <groupId>org.apache.maven.plugins</groupId>
     <artifactId>maven-jar-plugin</artifactId>
     <configuration>
       <archive><manifest><addDefaultImplementationEntries>true</addDefaultImplementationEntries></manifest></archive>
     </configuration>
   </plugin>
   ```

4. **Bring its libraries along.** Shade them into the jar, relocating their packages, or drop their jars into the
   same folder.
5. **Install it** by putting the jar in a blueprints folder: `~/.jgen/blueprints`, the installation's `blueprints/`,
   or a folder named in `JGEN_BLUEPRINTS`. The launcher puts every jar in these folders on JGen's class path when it
   starts, and that is where extensions are discovered.

An extension can live in the same jar as a blueprint that uses it, but a jar of its own that several blueprints
require is easier to share and version. That is what `jgen-extension` generates: the jar contains only the
extensions.

**Blueprints fetched from GitHub can't contribute extensions.** A blueprint loaded with `jgen -g github:owner/repo`
is loaded in isolation, after start-up, so extension classes inside it aren't discovered. If it `requires` them,
JGen reports them as not installed. Publish the extension as a jar that users install into a blueprints folder,
and have the blueprint require it.

## `requires`: what a blueprint needs

A blueprint that depends on an extension says so in `blueprint.json`:

```json
{
  "name": "demo",
  "templateFolder": "demo-template",
  "requires": ["demo-kebab", "demo", "demo-subst@0.2"],
  "inputFields": [ … ]
}
```

- **Format.** Each entry is a name, optionally with a minimum version (`name@version`). The version is compared with
  the jar's `Implementation-Version`, and a jar without one (a local build) is accepted. The `kind:name` form is
  accepted too.
- **When it is checked.** When the blueprint loads, before its input fields are read. A missing pack is therefore
  reported as missing rather than as an unknown rule, and the message names what to install and where.
- **The generation record.** `.jgen/generation.json` lists the added (not built-in) extensions the project depended
  on, as `kind:name@version`:
  - every added path tag;
  - the added engines that rendered files;
  - the packs whose rules the blueprint uses;
  - whatever it requires.

  `jgen -r` refuses to [regenerate](/regeneration/) when one of them is missing, rather than produce different
  output.

## Testing an extension

The generated skeleton's test shows the pattern. Extensions on the test class path are discovered through their
services files exactly as JGen discovers them, so a test can generate a project with a blueprint that uses them and
assert on the result. Keep that blueprint in `src/test/resources` (`META-INF/blueprint.json` and its template folder,
with no init hook), as `jgen-extension` does: the tests see it, and the jar doesn't expose it.

```java
@Test void thePathTagNamesAFileAfterAnInput() throws Exception {
    Path project = generate(Map.of("projectName", "orderDesk"));
    assertTrue(Files.isRegularFile(project.resolve("order-desk.md")));
}

@Test void theLanguagePackValidatesAndHelps() {
    assertTrue(Extensions.rule("DEMO_LABEL").isValid("order-desk"));
    assertEquals("order-desk", Extensions.helpers().get("demoLabel").apply("Order Desk"));
}
```

For a unit test without a services file, `Extensions.register(new MyTag())` adds an extension and
`Extensions.reset()` forgets it again.

## Rules that keep extensions safe

- **Unique names.** Extension names are unique across all three kinds, and the built-in names are taken, so a
  built-in can't be replaced.
- **Unique claims.** No two engines may claim the same file extension.
- **No overriding.** A pack can't redefine a built-in rule such as `JAVA_IDENTIFIER`, another pack's rule, or an
  existing helper.
- **Loud failures.** A clash stops JGen at start-up with both classes named, rather than letting one extension
  silently win.

{% endraw %}
