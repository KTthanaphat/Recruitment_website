import type { Language } from "@/types/recruitment";

export type DepartmentSectionRow = {
  id: string;
  site: string;
  dep: string;
  sec: string;
  depEn: string;
  secEn: string;
};

export type SelectOption = {
  value: string;
  label: string;
};

/** Resolve a canonical Thai stored value into the label for the active UI language. */
export function organizationLabel(rows: DepartmentSectionRow[], language: Language, site: string, value: string | null | undefined, kind: "department" | "section") {
  const raw = value?.trim() ?? "";
  if (!raw) return raw;
  const translations = new Set<string>();
  for (const row of rows) {
    if (!siteMatches(row, site)) continue;
    const [thai, english] = kind === "department" ? [row.dep, row.depEn] : [row.sec, row.secEn];
    if (raw !== thai && raw !== english) continue;
    const label = language === "th" ? thai : english;
    if (label) translations.add(label);
  }
  return translations.size === 1 ? [...translations][0] : raw;
}

export function parseDepartmentSectionCsv(csv: string): DepartmentSectionRow[] {
  const [headerLine, ...lines] = csv.trim().split(/\r?\n/);
  const headers = parseCsvLine(headerLine);
  return lines
    .map((line) => {
      const cells = parseCsvLine(line);
      const row = Object.fromEntries(headers.map((header, index) => [header, cells[index] ?? ""]));
      return {
        id: row.dep_sec_id?.trim() ?? "",
        site: row.site?.trim() ?? "",
        dep: row.dep?.trim() ?? "",
        sec: row.sec?.trim() ?? "",
        depEn: row.dep_en?.trim() ?? "",
        secEn: row.sec_en?.trim() ?? ""
      };
    })
    .filter((row) => row.id && row.site && (row.dep || row.depEn));
}

export function departmentOptions(rows: DepartmentSectionRow[], language: Language, site: string): SelectOption[] {
  return uniqueOptions(rows
    .filter((row) => siteMatches(row, site))
    .map((row) => ({
      value: canonicalDepartment(row),
      label: language === "th" ? row.dep || canonicalDepartment(row) : row.depEn || canonicalDepartment(row)
    })));
}

export function sectionOptionsForDepartment(rows: DepartmentSectionRow[], language: Language, site: string, department: string): SelectOption[] {
  const normalized = department.trim();
  if (!normalized) return [];
  const options = uniqueOptions(rows
    .filter((row) => siteMatches(row, site) && departmentMatches(row, normalized))
    .map((row) => ({
      value: canonicalSection(row),
      label: language === "th" ? row.sec || canonicalSection(row) : row.secEn || canonicalSection(row)
    }))
    .filter((option) => option.value));

  const labelCounts = new Map<string, number>();
  for (const { label } of options) {
    const key = label.toLowerCase();
    labelCounts.set(key, (labelCounts.get(key) ?? 0) + 1);
  }
  return options.map((option) => (labelCounts.get(option.label.toLowerCase()) ?? 0) > 1
    ? { ...option, label: `${option.label} (${option.value})` }
    : option);
}

export function resolveRequisitionOrganization(rows: DepartmentSectionRow[], site: string, department: string, section: string) {
  const departmentKey = department.trim().toLowerCase();
  const sectionKey = section.trim().toLowerCase();
  const departments = rows.filter((row) => row.site === site
    && [row.dep, row.depEn].some((label) => label.toLowerCase() === departmentKey));
  const sections = sectionKey
    ? departments.filter((row) => [row.sec, row.secEn].some((label) => label.toLowerCase() === sectionKey))
    : [];

  return {
    department: uniqueLabel(sections.map(canonicalDepartment))
      ?? uniqueLabel(departments.map(canonicalDepartment))
      ?? department,
    section: uniqueLabel(sections.map(canonicalSection)) ?? section
  };
}

function uniqueLabel(labels: string[]) {
  const distinct = new Set(labels.filter(Boolean));
  return distinct.size === 1 ? [...distinct][0] : undefined;
}

export function appendLegacyOption(options: SelectOption[], value: string | null | undefined): SelectOption[] {
  const trimmed = value?.trim();
  if (!trimmed || options.some((option) => option.value === trimmed)) return options;
  return [...options, { value: trimmed, label: trimmed }];
}

function parseCsvLine(line: string) {
  const cells: string[] = [];
  let current = "";
  let quoted = false;
  for (let index = 0; index < line.length; index += 1) {
    const char = line[index];
    const next = line[index + 1];
    if (char === "\"" && quoted && next === "\"") {
      current += "\"";
      index += 1;
    } else if (char === "\"") {
      quoted = !quoted;
    } else if (char === "," && !quoted) {
      cells.push(current);
      current = "";
    } else {
      current += char;
    }
  }
  cells.push(current);
  return cells;
}

function siteMatches(row: DepartmentSectionRow, site: string) {
  return !site || row.site === site;
}

function departmentMatches(row: DepartmentSectionRow, department: string) {
  return canonicalDepartment(row) === department || row.dep === department || row.depEn === department;
}

function canonicalDepartment(row: DepartmentSectionRow) {
  return (row.dep || row.depEn).trim();
}

function canonicalSection(row: DepartmentSectionRow) {
  return (row.sec || row.secEn).trim();
}

function uniqueOptions(options: SelectOption[]) {
  const seen = new Set<string>();
  return options.filter((option) => {
    if (!option.value || seen.has(option.value)) return false;
    seen.add(option.value);
    return true;
  });
}
