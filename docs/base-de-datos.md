# Base de datos del catálogo de prompts (Supabase / Postgres)

Esquema para publicar los estilos de este repositorio como un catálogo consultable:
búsqueda de texto completo, filtros por categoría y etiqueta, envío de prompts por la
comunidad con moderación, historial de versiones, favoritos y calificaciones.

El `README.md` sigue siendo la fuente de la verdad: `supabase/seed.sql` se **genera** a partir de él.

## Archivos

| Archivo | Qué contiene |
|---|---|
| `supabase/migrations/20261213000000_prompt_catalog.sql` | Tablas, índices, triggers, permisos, RLS y la función `search_prompts` |
| `supabase/scripts/readme_to_seed.py` | Lee el README y genera el seed (18 estilos, imágenes, créditos, etiquetas) |
| `supabase/seed.sql` | Datos iniciales generados (idempotente: se puede ejecutar varias veces) |
| `supabase/tests/run_local.sh` | Levanta un Postgres temporal y ejecuta las 36 pruebas |
| `supabase/tests/rls_test.sql` | Pruebas de RLS, triggers y contadores |
| `supabase/tests/supabase_stub.sql` | Simula `auth.users`, `auth.uid()` y los roles de Supabase (solo para pruebas locales) |

## Diagrama entidad-relación

```mermaid
erDiagram
  AUTH_USERS ||--|| PROFILES : "crea (trigger)"
  CATEGORIES ||--o{ PROMPTS : agrupa
  PROFILES  |o--o{ PROMPTS : "es autor de"
  PROMPTS   ||--o{ PROMPT_VERSIONS : "historial"
  PROMPTS   ||--o{ PROMPT_IMAGES : "ejemplos"
  PROMPTS   ||--o{ PROMPT_TAGS : ""
  TAGS      ||--o{ PROMPT_TAGS : ""
  PROMPTS   ||--o{ PROMPT_TOOLS : ""
  TOOLS     ||--o{ PROMPT_TOOLS : ""
  PROFILES  ||--o{ FAVORITES : ""
  PROMPTS   ||--o{ FAVORITES : ""
  PROFILES  ||--o{ RATINGS : ""
  PROMPTS   ||--o{ RATINGS : ""

  PROMPTS {
    bigint id PK
    text slug UK
    text title
    text body
    prompt_format format "plain | markdown | yaml"
    prompt_status status "draft | pending_review | published | archived"
    int version
    source_platform source_platform "x | note | wechat | red | ..."
    int favorites_count
    numeric rating_avg "calculada"
    tsvector search "calculada"
  }
  CATEGORIES {
    smallint id PK
    text code UK "A..F"
    text slug UK
  }
  PROFILES {
    uuid id PK
    citext username UK
    user_role role "user | moderator | admin"
  }
```

## Tablas

| Tabla | Propósito | Notas clave |
|---|---|---|
| `profiles` | Un perfil por usuario de Supabase Auth | Se crea solo al registrarse; el usuario **no** puede cambiar su `role` |
| `categories` | Grupos A–F del README | `code` (A–F) y `slug` únicos |
| `tools` | NotebookLM, Kael.im… | Con qué herramienta se probó el prompt |
| `tags` | Etiquetas libres | `minimal`, `neon`, `yaml-spec`… |
| `prompts` | El prompt actual y sus metadatos | Cuerpo, formato, idioma, crédito de la fuente, contadores y vector de búsqueda |
| `prompt_versions` | Historial inmutable | Lo escribe un trigger cada vez que cambia `body` o `format` |
| `prompt_images` | Diapositivas de ejemplo | Ruta en Storage **o** URL externa (exactamente una) |
| `prompt_tags`, `prompt_tools` | Relaciones muchos a muchos | Clave primaria compuesta + índice en la segunda columna |
| `favorites` | Marcadores privados | Solo los ve su dueño |
| `ratings` | Calificación pública de 1 a 5 | Una por usuario y prompt; mantiene `rating_avg` |

## Flujo de publicación

```mermaid
stateDiagram-v2
  [*] --> draft: el autor crea
  draft --> pending_review: el autor envía
  pending_review --> draft: el autor retira
  pending_review --> published: moderador aprueba
  published --> archived: moderador archiva
  draft --> [*]: el autor elimina
```

- El autor edita solo en `draft` o `pending_review`. Una vez publicado, solo un moderador lo modifica.
- `published_at` se fija automáticamente al publicar.

## Seguridad (Row Level Security)

| Quién | Puede |
|---|---|
| Visitante (`anon`) | Leer prompts publicados, sus imágenes, etiquetas, versiones y calificaciones; usar `search_prompts` |
| Usuario registrado | Lo anterior + crear borradores, editar los suyos, marcar favoritos y calificar prompts publicados |
| Moderador / admin | Ver y editar todo, publicar, gestionar categorías, herramientas y etiquetas |

Medidas aplicadas (según las buenas prácticas de Supabase para Postgres):

1. **RLS activado en todas las tablas** expuestas, con `(select auth.uid())` para que la función se evalúe una sola vez por consulta.
2. **Permisos por columna**: el cliente no puede escribir `author_id`, `version`, contadores ni fechas; tampoco su propio `role`.
3. **Funciones auxiliares en el esquema `private`** (no expuesto por la API), con `security definer` y `search_path = ''`.
4. **Índice en cada clave foránea** y en las columnas usadas por las políticas.
5. **Índices parciales** para el catálogo publicado (recientes, populares) y la cola de moderación.

## Búsqueda

`prompts.search` es un `tsvector` calculado con pesos: título (A) > resumen (B) > cuerpo (C).
Se usa la configuración `simple` (sin reducción de palabras a su raíz) porque los prompts
mezclan inglés, japonés y español. Índice GIN.

Desde el cliente:

```js
const { data } = await supabase.rpc('search_prompts', { q: 'neon collage', category: 'D' })
```

`category` acepta el código (`D`) o el slug (`artistic-avant-garde`). Máximo 100 resultados por página (`lim`, `off`).

## Cómo usarlo

### Probar en local (sin cuenta de Supabase)

```bash
bash supabase/tests/run_local.sh
```

### Regenerar el seed tras editar el README

```bash
python3 supabase/scripts/readme_to_seed.py
```

Para un nuevo estilo, añade su encabezado al diccionario `STYLES` del script (slug, título, categoría, resumen, etiquetas).
Con `--check` el script falla si el seed está desactualizado (útil en integración continua).

### Aplicar en un proyecto de Supabase

```bash
supabase init
```

```bash
supabase link --project-ref <tu-proyecto>
```

```bash
supabase db push
```

```bash
psql "$SUPABASE_DB_URL" -f supabase/seed.sql
```

Para nombrar al primer moderador, en el editor SQL del panel:

```sql
update public.profiles set role = 'admin' where id = '<uuid-del-usuario>';
```

## Pendiente para una segunda fase

- Bucket de Storage `prompt-images` con sus políticas (hoy las imágenes apuntan a hackmd.io).
- Colecciones de prompts creadas por usuarios.
- Traducciones del mismo prompt (`prompt_translations`) si se publica en varios idiomas.
- Búsqueda semántica con `pgvector` si el catálogo crece.
