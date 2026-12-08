# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Development Commands

- `npm run dev` - Start development server with hot reload
- `npm run build` - Build for production (runs TypeScript compiler + Vite build)
- `npm run lint` - Run ESLint with TypeScript support
- `npm run preview` - Preview production build locally

## Project Architecture

This is a React 19 + Vite 7 + TypeScript 5 project using ES modules throughout.

### TypeScript Configuration

- Uses project references pattern with separate configs for app (`tsconfig.app.json`) and build tools (`tsconfig.node.json`)
- App config targets ES2022 with strict TypeScript settings and React JSX support
- Modern module resolution with `verbatimModuleSyntax` and `noUncheckedSideEffectImports` enabled

### Build System

- Vite with React plugin for Fast Refresh
- ES modules with bundler module resolution
- React 18+ patterns (createRoot, StrictMode) in `main.tsx`

### Code Standards

- ESLint 9+ flat config with JavaScript, TypeScript, and React rules
- Targets `**/*.{ts,tsx}` files with browser globals
- Component-scoped CSS files alongside TSX components
- Built-in dark/light theme support using CSS custom properties

### Typography

- **Primary Font**: Google Fonts Montserrat (all weights: 100-900, normal & italic)
- **Font Loading**: Preconnect optimization for better performance
- **Fallback**: Sans-serif system fonts
- **Integration**: Applied globally via CSS base layer in `src/index.css`

### Icons

- **Icon Library**: Lucide React for all UI icons
- **Usage**: Always prefer lucide-react icons over other icon libraries
- **Import Pattern**: Always use "Icon" suffix (e.g., `import { MailIcon, LockIcon, DatabaseIcon } from "lucide-react"`)
- **Naming Convention**: All lucide-react imports must end with "Icon" for consistency
- **Fallback**: Use semantically appropriate icons when specific brand icons are not available
- **Consistency**: Maintain consistent icon sizing and styling across components

### File Organization

- Entry point: `src/main.tsx` (Redux Provider only)
- Main component: `src/App.tsx` (HashRouter setup)
- Global styles: `src/index.css`
- Assets in `src/assets/`
- Vite type definitions in `src/vite-env.d.ts`
- All reusable components should be created in the `src/components/` folder
- Redux for state management in `src/redux/` folder
- All helper functions in `src/utils/` folder
- Schema types centralized in `src/schemaTypes/` folder
- Responsive design required: maintain three breakpoints sm, md, lg (Tailwind CSS classes)

### File Naming Conventions

| Type            | Convention              | Example                                            |
| --------------- | ----------------------- | -------------------------------------------------- |
| Page folders    | CamelCase               | `Locations/`, `BrokerageCarriers/`                 |
| Page files      | CamelCase               | `LocationList.tsx`, `LocationDetails.tsx`          |
| Component files | lowercase-kebab         | `location-table.tsx`, `location-add-edit-form.tsx` |
| Redux slices    | camelCase + Slice       | `locationSlice.ts`                                 |
| Redux actions   | camelCase + Actions     | `locationActions.ts`                               |
| Schema types    | camelCase + SchemaTypes | `locationSchemaTypes.ts`                           |

### Comment Style

**Always use `/* ... */` style comments, never `//`**

```typescript
/* Good - Block comments */
/* Declarations */
const dispatch = useAppDispatch();

/* Bad - Line comments */
// Declarations  ← NEVER use this style
```

Section comments in components:

```typescript
/* Declarations */
const dispatch = useAppDispatch();

/* Selectors */
const data = useAppSelector(selectData);

/* State */
const [isOpen, setIsOpen] = useState(false);

/* Functions - Fetch data */
const fetchData = () => {
  /* ... */
};

/* Effects - Initial load */
useEffect(() => {
  /* ... */
}, []);
```

### Routes Structure

```
src/routes/
├── AppRoutes.tsx        # Renders the routes inside the app layout
└── appRouteList.tsx     # Route definitions, also used by the sidebar
```

### Navigation Setup

- Uses HashRouter in App.tsx
- Add a page by adding an `AppRoute` entry to `appRouteList.tsx`
- No route guards or login page yet

### Pages Structure and Organization

Each page should follow the standardized folder structure:

```
src/pages/{EntityName}/
├── {EntityName}List.tsx              # Main list page (CamelCase)
├── {EntityName}Details.tsx           # Details page (CamelCase)
├── {EntityName}AuditLog.tsx          # Audit log page if needed (CamelCase)
└── components/
    ├── {entity}-table.tsx            # Table with columns & actions (lowercase-kebab)
    ├── {entity}-add-edit-form.tsx    # Add/Edit form - self-contained (lowercase-kebab)
    ├── {entity}-detail-tabs.tsx      # Detail tabs navigation (lowercase-kebab)
    └── archive-{entity}.tsx          # Delete/archive modal (lowercase-kebab)
```

Example:

```
src/pages/Locations/
├── LocationList.tsx
├── LocationDetails.tsx
├── LocationAuditLog.tsx
└── components/
    ├── location-table.tsx
    ├── location-add-edit-form.tsx
    ├── location-detail-tabs.tsx
    └── archive-location.tsx
```

#### Schema Types (Centralized)

All schemas and types are stored in `src/schemaTypes/{entity}SchemaTypes.ts`:

```
src/schemaTypes/
└── locationSchemaTypes.ts    # All schemas and types for location entity
```

#### Redux Structure

```
src/redux/
├── slices/
│   └── locationSlice.ts      # Redux slice
└── actions/
    └── locationActions.ts    # Async thunk actions
```

### Code Arrangement Order

Follow this order in all page and component files:

```typescript
/* Imports - grouped by type */
import { useEffect, useState } from "react";
import { useNavigate } from "react-router-dom";
import { Button } from "@/components/ui/button";
import { useAppDispatch, useAppSelector } from "@/redux/store";
import { getLocations } from "@/redux/actions/locationActions";
import type { LocationEntity } from "@/schemaTypes/locationSchemaTypes";
import LocationTable from "./components/location-table";

const LocationList = () => {
  /* Declarations */
  const dispatch = useAppDispatch();
  const { showOverlay, hideOverlay } = useGlobalOverlay();

  /* Selectors */
  const locations = useAppSelector(selectLocations);

  /* Custom Hooks */
  const { filters, setFilters } = useFilterPersistence({ /* ... */ });

  /* State */
  const [selectedId, setSelectedId] = useState<number | null>(null);

  /* Functions */
  const fetchData = () => { /* ... */ };
  const handleAdd = () => { /* ... */ };

  /* Effects - MINIMAL */
  useEffect(() => { fetchData(); }, []);

  /* Constants */
  const currentPage = Number(filters.page) || 1;

  /* Return JSX */
  return <div>{/* ... */}</div>;
};

export default LocationList;
```

### API Call Colocalization Pattern

**Place API calls in the components that use them.**

| Component          | Responsibilities                              | API Calls                    |
| ------------------ | --------------------------------------------- | ---------------------------- |
| **List Page**      | Fetch list, manage filters, provide callbacks | `GET /entities`              |
| **Form Component** | Fetch by ID (edit), create, update            | `GET/:id`, `POST`, `PUT/:id` |
| **Delete Modal**   | Perform delete/archive                        | `DELETE/:id`                 |

#### Pattern Flow

```
List Page opens Form (passes callbacks only, NOT data)
  ↓
Form Component handles:
  - Fetch data by ID (in edit mode)
  - Form validation
  - API call (POST/PUT)
  - Success: Call onCreateSuccess/onUpdateSuccess callback
  ↓
List Page receives callback:
  - Refresh list
  - Close overlay
```

#### Key Rules

- List page ONLY manages list data fetching
- Form receives `entityId` (not full object) in edit mode
- Form fetches its own data in edit mode
- Parent provides callbacks (`onCreateSuccess`, `onUpdateSuccess`, `onDeleteSuccess`)
- Callbacks refresh list data and close overlays

## Redux Configuration

### Store Structure

```
src/redux/
├── slices/          # Redux slices (e.g., userSlice.ts, locationSlice.ts)
├── actions/         # Async actions (e.g., userActions.ts, locationActions.ts)
└── store/
    ├── index.ts     # Store configuration with persistence
    └── root.reducer.ts # Root reducer combining all slices
```

### Redux Persist Setup

- Uses `redux-persist` for localStorage persistence
- Simple Provider setup (no PersistGate) - app renders immediately
- Persisted state rehydrates asynchronously in background
- Only `user` slice is persisted (whitelist configuration)
- Includes typed hooks: `useAppDispatch` and `useAppSelector`
- Provides `purge()` function for clearing persisted state

### User Management

- User slice includes: `user`, `token`, `isAuthenticated`, `isLoading`, `error`
- User interface includes: `id`, `name`, `email`, `role`
- useUser hook provides: `user`, `token`, `role`, `logout`, `isLoading`, `error`, `isAuthenticated`
- Logout functionality clears Redux state and localStorage tokens

### API Integration

- **Axios Interceptor**: Use `getAxios()` from `src/utils/axios.ts` for ALL API calls
- **Configuration**: Interceptor automatically handles authentication tokens and 401 errors
- **Usage Pattern**: `const api = getAxios(); const response = await api.get('/endpoint');`
- **Environment**: API base URL configured via `VITE_API_BASE_URL` in `.env`
- **Token Management**: Automatically adds Bearer token from Redux store to requests
- **Error Handling**: 401 responses automatically trigger logout via Redux dispatch
