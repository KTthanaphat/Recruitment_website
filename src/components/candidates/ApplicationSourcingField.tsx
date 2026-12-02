import { Field, SelectInput } from "@/components/ui/Field";
import { translate } from "@/lib/i18n/dictionary";
import type { ApplicationSourcingType, Language } from "@/types/recruitment";

export function isApplicationSourcingType(value: unknown): value is ApplicationSourcingType {
  return value === "passive" || value === "active";
}

export function applicationSourcingLabel(language: Language, value?: ApplicationSourcingType | null) {
  return translate(language, value === "passive" ? "applicationSourcingPassive" : value === "active" ? "applicationSourcingActive" : "applicationSourcingUnrecorded");
}

export function ApplicationSourcingField({ language, defaultValue, value, onChange }: { language: Language; defaultValue?: ApplicationSourcingType | null; value?: ApplicationSourcingType | ""; onChange?: (value: ApplicationSourcingType) => void }) {
  return (
    <Field label={translate(language, "applicationSourcingType")}>
      <SelectInput name="sourcing_type" defaultValue={defaultValue ?? ""} value={value} onChange={event => { if (isApplicationSourcingType(event.target.value)) onChange?.(event.target.value); }}>
        <option value="" disabled>{translate(language, value === undefined ? "applicationSourcingPlaceholder" : "applicationSourcingUnrecorded")}</option>
        <option value="passive">{applicationSourcingLabel(language, "passive")}</option>
        <option value="active">{applicationSourcingLabel(language, "active")}</option>
      </SelectInput>
      <p className="text-xs font-normal text-slate">{translate(language, "applicationSourcingHelp")}</p>
    </Field>
  );
}
