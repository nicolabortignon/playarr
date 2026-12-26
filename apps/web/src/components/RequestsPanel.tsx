import type { RequestSettingsInfo, RequestSettingsPatch } from '@playarr/shared';
import { ChevronDown } from 'lucide-react';
import { Link } from 'react-router';
import { ApiError } from '../lib/api';
import { formatBytes } from '../lib/format';
import { useRequestSettings, useSaveRequestSettings } from '../lib/queries';
import { cn } from '../lib/cn';
import { AwayNotice, SettingsSection, Switch } from './SettingsControls';
import { InlineError } from './States';
import { fieldClass, TextField } from './TextField';

const DEFAULT_LABEL = 'Library manager default';

/** Settings → Wishlist controls searches. Save-only lists are an account setting. */
export function RequestsPanel() {
  const { data, error, refetch, isFetching } = useRequestSettings();
  const save = useSaveRequestSettings();
  const change = (patch: RequestSettingsPatch) => save.mutate(patch);

  if (error instanceof ApiError && error.status === 403) {
    return <AwayNotice />;
  }
  if (error && !data) return <InlineError error={error} onRetry={() => void refetch()} retrying={isFetching} />;
  if (!data) return <PanelSkeleton />;

  if (!data.manager) {
    return (
      <p className="max-w-prose type-body text-paper-dim">
        Choose a save-only wishlist in{' '}
        <Link to="/settings/accounts" className="text-accent hover:underline">
          Accounts
        </Link>{' '}
        to keep albums on this server. For automatic searches, connect a library manager in{' '}
        <Link to="/settings/sources" className="text-accent hover:underline">
          Sources
        </Link>
        .
      </p>
    );
  }

  return (
    <div>
      <SettingsSection title="Wishlist searches" description="Choose how each account uses its wishlist in Settings → Accounts. Save-only lists work even when searches are off.">
        <div className="divide-y divide-line">
          <Switch
            label="Send wishlist additions to the library manager"
            description="Turn this off to stop new additions from accounts that use the library manager, including those that need approval."
            checked={data.enabled}
            onChange={(enabled) => change({ enabled })}
          />
          <Switch
            label="Search as soon as an album reaches the library manager"
            description="When this is off, the library manager marks the album as wanted and searches on its own schedule."
            checked={data.searchOnAdd}
            onChange={(searchOnAdd) => change({ searchOnAdd })}
          />
        </div>
      </SettingsSection>

      <SettingsSection
        title="Where new artists go"
        description="The library manager uses these settings for new artists. Existing artists keep their settings."
      >
        <Destination info={data} onChange={change} retry={() => void refetch()} retrying={isFetching} />
      </SettingsSection>
    </div>
  );
}

function Destination({
  info,
  onChange,
  retry,
  retrying,
}: {
  info: RequestSettingsInfo;
  onChange: (patch: RequestSettingsPatch) => void;
  retry: () => void;
  retrying: boolean;
}) {
  if (!info.options) {
    return (
      <InlineError error={info.error} onRetry={retry} retrying={retrying}>
        Couldn’t get the choices from the library manager
      </InlineError>
    );
  }
  const { rootFolders, qualityProfiles, metadataProfiles } = info.options;
  return (
    <div className="space-y-4">
      <SelectField
        label="Root folder"
        value={info.rootFolderPath}
        options={rootFolders.map((r) => ({
          value: r.path,
          label: r.freeSpace !== undefined ? `${r.path} · ${formatBytes(r.freeSpace)} free` : r.path,
        }))}
        onChange={(v) => onChange({ rootFolderPath: v ?? null })}
      />
      <SelectField
        label="Quality profile"
        value={info.qualityProfileId}
        options={qualityProfiles.map((p) => ({ value: p.id, label: p.name }))}
        onChange={(v) => onChange({ qualityProfileId: v ?? null })}
      />
      <SelectField
        label="Metadata profile"
        value={info.metadataProfileId}
        options={metadataProfiles.map((p) => ({ value: p.id, label: p.name }))}
        onChange={(v) => onChange({ metadataProfileId: v ?? null })}
      />
      <p className="type-small text-muted">
        {DEFAULT_LABEL} is the root folder’s own setting, or the value in Playarr’s .env file when there is one.
      </p>
    </div>
  );
}

/** A select whose first option means "nothing chosen here". */
function SelectField<T extends string | number>({
  label,
  value,
  options,
  onChange,
}: {
  label: string;
  value: T | undefined;
  options: { value: T; label: string }[];
  onChange: (v: T | undefined) => void;
}) {
  // A choice the library manager no longer has still shows, so it's clear why the default is used.
  const missing = value !== undefined && !options.some((o) => o.value === value);
  return (
    <TextField label={label}>
      <span className="relative block">
        <select
          value={value === undefined ? '' : String(value)}
          onChange={(e) => {
            const raw = e.target.value;
            const picked = options.find((o) => String(o.value) === raw);
            onChange(picked?.value ?? (missing && raw === String(value) ? value : undefined));
          }}
          className={cn(fieldClass, 'appearance-none truncate pr-9')}
        >
          <option value="">{DEFAULT_LABEL}</option>
          {missing && <option value={String(value)}>{`${typeof value === 'number' ? `#${value}` : value} (no longer in the library manager)`}</option>}
          {options.map((o) => (
            <option key={o.value} value={String(o.value)}>
              {o.label}
            </option>
          ))}
        </select>
        <ChevronDown aria-hidden className="pointer-events-none absolute top-1/2 right-3 size-4 -translate-y-1/2 text-muted" />
      </span>
    </TextField>
  );
}

function PanelSkeleton() {
  return (
    <div aria-busy="true" aria-label="Loading" className="max-w-prose space-y-3">
      {[0, 1].map((i) => (
        <div key={i} className="h-14 animate-pulse rounded-lg bg-paper/5" />
      ))}
      <div className="mt-10 space-y-3">
        {[0, 1, 2].map((i) => (
          <div key={i} className="h-11 animate-pulse rounded-lg bg-paper/5" />
        ))}
      </div>
    </div>
  );
}
