create schema if not exists ref;
create schema if not exists ops;
create schema if not exists obs;
create schema if not exists feat;
create schema if not exists ml;
create schema if not exists api;

create table if not exists ref.data_source (
    source_code              text primary key
                             check (source_code ~ '^[A-Z0-9_]+$'),
    agency_name_th           text,
    agency_name_en           text not null,
    dataset_name             text not null,
    homepage_url             text,
    access_method            text not null
                             check (access_method in ('api', 'scrape', 'file_download', 'manual', 'derived')),
    update_frequency         text not null
                             check (update_frequency in ('daily', 'weekly', 'monthly', 'quarterly', 'annual', 'irregular')),
    release_lag_rule         text,
    license_note             text,
    notes                    text,
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now()
);

create table if not exists ref.calendar_month (
    month_start              date primary key
                             check (month_start = date_trunc('month', month_start)::date),
    year_ce                  smallint not null,
    month                    smallint not null check (month between 1 and 12),
    year_be                  smallint generated always as (year_ce + 543) stored,
    quarter                  smallint generated always as (((month - 1) / 3) + 1) stored,
    month_end                date not null,
    days_in_month            smallint not null check (days_in_month between 28 and 31),
    month_abbr_th            text not null,
    is_hommali_harvest       boolean not null,
    oae_crop_year_be         smallint not null,
    check (month_end = (month_start + interval '1 month - 1 day')::date),
    check (extract(year from month_start) = year_ce and extract(month from month_start) = month)
);

create table if not exists ref.province (
    province_code            smallint primary key check (province_code between 10 and 99),
    name_th                  text not null unique,
    name_en                  text,
    created_at               timestamptz not null default now()
);

create table if not exists ref.province_group (
    group_code               text primary key check (group_code ~ '^[A-Z0-9_]+$'),
    name_th                  text not null,
    name_en                  text,
    aggregation_rule         text not null default 'simple_mean_of_provinces',
    notes                    text
);

create table if not exists ref.province_group_member (
    group_code               text not null references ref.province_group (group_code) on delete cascade,
    province_code            smallint not null references ref.province (province_code),
    primary key (group_code, province_code)
);
create index if not exists ix_pgm_province on ref.province_group_member (province_code);

create table if not exists ref.currency (
    currency_id              char(3) primary key check (currency_id ~ '^[A-Z]{3}$'),
    name_th                  text not null,
    name_en                  text not null,
    quote_units              integer not null default 1 check (quote_units in (1, 100, 1000))
);

create table if not exists ref.cpi_region (
    region_code              text primary key,
    name_th                  text not null,
    name_en                  text not null
);

create table if not exists ref.cpi_commodity (
    commodity_code           char(5) primary key check (commodity_code ~ '^[0-9]{5}$'),
    name_th                  text not null,
    level                    smallint check (level between 1 and 3),
    parent_code              char(5) references ref.cpi_commodity (commodity_code),
    is_analytical_group      boolean not null default false
);

create table if not exists ref.price_series (
    series_code              text primary key check (series_code ~ '^[A-Z0-9_]+$'),
    source_code              text not null references ref.data_source (source_code),
    source_series_id         text,
    description_th           text,
    description_en           text not null,
    commodity                text not null check (commodity in ('rice', 'fertilizer', 'crude_oil')),
    product_grade            text,
    country                  text not null,
    market_level             text not null
                             check (market_level in ('farmgate', 'wholesale', 'export_fob', 'world_reference')),
    currency                 char(3) not null check (currency in ('THB', 'USD')),
    unit                     text not null check (unit in ('THB/t', 'USD/t', 'USD/bbl')),
    unit_conversion_note     text,
    is_target                boolean not null default false,
    is_public                boolean not null default false,
    notes                    text,
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now()
);
create index if not exists ix_price_series_source on ref.price_series (source_code);
create unique index if not exists ux_price_series_one_target on ref.price_series (is_target) where is_target;

create table if not exists ref.team_member (
    user_id                  uuid primary key references auth.users (id) on delete cascade,
    team_role                text not null check (team_role in ('admin', 'data_engineer', 'data_scientist', 'ml_engineer', 'viewer')),
    added_at                 timestamptz not null default now()
);

create table if not exists ops.ingestion_run (
    run_id                   bigint generated always as identity primary key,
    pipeline_name            text not null,
    source_code              text references ref.data_source (source_code),
    trigger_type             text not null default 'manual'
                             check (trigger_type in ('manual', 'schedule', 'backfill', 'retrain')),
    started_at               timestamptz not null default now(),
    finished_at              timestamptz,
    status                   text not null default 'running'
                             check (status in ('running', 'succeeded', 'failed', 'partial')),
    rows_read                integer check (rows_read >= 0),
    rows_inserted            integer check (rows_inserted >= 0),
    rows_updated             integer check (rows_updated >= 0),
    rows_rejected            integer check (rows_rejected >= 0),
    code_version             text,
    parameters               jsonb not null default '{}'::jsonb,
    error_message            text,
    check (finished_at is null or finished_at >= started_at)
);
create index if not exists ix_ingestion_run_source_started on ops.ingestion_run (source_code, started_at desc);

create table if not exists ops.source_file (
    file_id                  bigint generated always as identity primary key,
    source_code              text not null references ref.data_source (source_code),
    storage_bucket           text not null default 'raw-sources',
    storage_path             text not null,
    original_filename        text not null,
    content_sha256           char(64) not null unique check (content_sha256 ~ '^[0-9a-f]{64}$'),
    size_bytes               bigint check (size_bytes >= 0),
    media_type               text,
    text_encoding            text,
    storage_category         text not null
                             check (storage_category in ('raw_archive', 'reference_doc', 'dataset_snapshot', 'derived_export')),
    retrieved_at             timestamptz,
    uploaded_at              timestamptz not null default now(),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    is_imported              boolean not null default false,
    imported_into            text[] not null default '{}',
    coverage_start           date,
    coverage_end             date,
    notes                    text,
    unique (storage_bucket, storage_path),
    check (coverage_end is null or coverage_start is null or coverage_end >= coverage_start)
);
create index if not exists ix_source_file_source on ops.source_file (source_code, retrieved_at desc);

create table if not exists ops.dataset_snapshot (
    snapshot_id              bigint generated always as identity primary key,
    snapshot_name            text not null unique,
    file_id                  bigint not null references ops.source_file (file_id),
    as_of_date               date not null,
    row_count                integer check (row_count >= 0),
    column_list              text[] not null default '{}',
    built_from               text,
    created_by_run_id        bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    notes                    text
);

create table if not exists ops.data_quality_result (
    result_id                bigint generated always as identity primary key,
    run_id                   bigint references ops.ingestion_run (run_id) on delete cascade,
    table_name               text not null,
    check_name               text not null,
    status                   text not null check (status in ('pass', 'warn', 'fail')),
    observed_value           numeric,
    threshold                numeric,
    details                  jsonb not null default '{}'::jsonb,
    checked_at               timestamptz not null default now()
);
create index if not exists ix_dq_table_checked on ops.data_quality_result (table_name, checked_at desc);
create index if not exists ix_dq_run on ops.data_quality_result (run_id);

create table if not exists ops.row_revision (
    revision_id              bigint generated always as identity primary key,
    table_schema             text not null,
    table_name               text not null,
    row_key                  jsonb not null,
    operation                char(1) not null check (operation in ('U', 'D')),
    old_row                  jsonb not null,
    new_row                  jsonb,
    changed_at               timestamptz not null default now(),
    changed_by               text not null default current_user,
    ingestion_run_id         bigint
);
create index if not exists ix_row_revision_table_time on ops.row_revision (table_schema, table_name, changed_at desc);
create index if not exists ix_row_revision_key on ops.row_revision using gin (row_key jsonb_path_ops);

create table if not exists obs.price_monthly (
    series_code              text not null references ref.price_series (series_code),
    period_month             date not null check (period_month = date_trunc('month', period_month)::date),
    price                    numeric(14, 4) not null check (price > 0),
    n_obs                    smallint check (n_obs >= 0),
    price_min                numeric(14, 4) check (price_min > 0),
    price_max                numeric(14, 4) check (price_max > 0),
    price_last               numeric(14, 4) check (price_last > 0),
    last_obs_date            date,
    is_partial_month         boolean not null default false,
    flag_low_obs             boolean not null default false,
    flag_range_outlier       boolean not null default false,
    quality_note             text,
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    primary key (series_code, period_month),
    check (price_min is null or price_max is null or price_min <= price_max),
    check (available_at >= period_month)
);
create index if not exists ix_price_monthly_period on obs.price_monthly (period_month);
create index if not exists ix_price_monthly_file on obs.price_monthly (source_file_id);

create table if not exists obs.price_period_avg (
    series_code              text not null references ref.price_series (series_code),
    period_code              text not null
                             check (period_code in ('JAN_MAR', 'JAN_JUN', 'JAN_SEP', 'JAN_DEC', 'CROP_YEAR_AUG_JUL')),
    period_start             date not null,
    period_end               date not null,
    year_be                  smallint not null,
    avg_price                numeric(14, 4) not null check (avg_price > 0),
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    primary key (series_code, period_code, period_start),
    check (period_end >= period_start)
);

create table if not exists obs.trade_report (
    report_id                bigint generated always as identity primary key,
    source_file_id           bigint not null unique references ops.source_file (file_id),
    report_title_th          text not null,
    report_subtitle_th       text,
    condition_text_th        text not null,
    report_year_be           smallint not null,
    currency                 text not null,
    product_code             text not null,
    product_name_th          text not null,
    quantity_unit            text not null,
    period_start             date not null,
    period_end               date not null,
    report_generated_at      timestamptz not null,
    data_latest_month        date not null,
    footer_source_th         text,
    footer_note_th           text,
    block_definitions        jsonb not null,
    created_at               timestamptz not null default now(),
    check (period_end >= period_start)
);

create table if not exists obs.export_trade_monthly (
    report_id                bigint not null references obs.trade_report (report_id) on delete cascade,
    row_seq                  smallint not null check (row_seq >= 1),
    row_rank                 smallint check (row_rank >= 1),
    partner_name_th          text not null,
    is_grand_total           boolean generated always as (partner_name_th = 'รวมทั้งหมด') stored,
    period_month             date not null check (period_month = date_trunc('month', period_month)::date),
    month_label_th           text not null,
    export_value_thb         numeric(18, 2) check (export_value_thb >= 0),
    export_quantity_t        numeric(14, 3) check (export_quantity_t >= 0),
    total_trade_value_thb    numeric(18, 2) check (total_trade_value_thb >= 0),
    total_trade_quantity_t   numeric(14, 3) check (total_trade_quantity_t >= 0),
    average_export_price_thb_per_ton numeric(14, 2)
        generated always as (
            case
                when export_quantity_t > 0 and export_value_thb is not null
                    then round((export_value_thb / 1000000.0) * 1000000.0 / export_quantity_t, 2)
            end
        ) stored,
    import_value_thb         numeric(18, 2) generated always as (
                                 total_trade_value_thb - coalesce(export_value_thb, 0)) stored,
    import_quantity_t        numeric(14, 3) generated always as (
                                 total_trade_quantity_t - coalesce(export_quantity_t, 0)) stored,
    flag_low_export_quantity boolean generated always as (
                                 coalesce(export_quantity_t < 5 and export_value_thb is not null, false)) stored,
    available_at             date not null,
    created_at               timestamptz not null default now(),
    primary key (report_id, partner_name_th, period_month),
    check (total_trade_value_thb is null or total_trade_value_thb >= coalesce(export_value_thb, 0)),
    check (total_trade_quantity_t is null or total_trade_quantity_t >= coalesce(export_quantity_t, 0))
);
create index if not exists ix_export_trade_total_month on obs.export_trade_monthly (period_month) where is_grand_total;
create index if not exists ix_export_trade_partner_month on obs.export_trade_monthly (partner_name_th, period_month);

create table if not exists obs.fx_rate_monthly (
    currency_id              char(3) not null references ref.currency (currency_id),
    period_month             date not null check (period_month = date_trunc('month', period_month)::date),
    buying_sight             numeric(12, 4) check (buying_sight > 0),
    buying_transfer          numeric(12, 4) not null check (buying_transfer > 0),
    selling                  numeric(12, 4) not null check (selling > 0),
    mid_rate                 numeric(12, 4) not null check (mid_rate > 0),
    mid_transfer_selling     numeric(12, 4) generated always as (round((buying_transfer + selling) / 2, 4)) stored,
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    primary key (currency_id, period_month),
    check (buying_transfer <= selling)
);

create table if not exists obs.cpi_monthly (
    region_code              text not null references ref.cpi_region (region_code),
    commodity_code           char(5) not null references ref.cpi_commodity (commodity_code),
    period_month             date not null check (period_month = date_trunc('month', period_month)::date),
    cpi_index                numeric(10, 4) not null check (cpi_index > 0),
    mom_pct                  numeric(8, 3),
    yoy_pct                  numeric(8, 3),
    ytd_avg_yoy_pct          numeric(8, 3),
    base_year                smallint not null default 2023,
    source_created_at        timestamptz,
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    primary key (region_code, commodity_code, period_month)
);

create table if not exists obs.diesel_retail_price_monthly (
    brand_scope              text not null check (brand_scope in ('PTT', 'ALL_BRANDS_MEDIAN')),
    grade                    text not null
                             check (grade in ('MAIN', 'HSD_REGULAR', 'B5', 'B7', 'B10', 'B20', 'PALM_DIESEL', 'PREMIUM')),
    period_month             date not null check (period_month = date_trunc('month', period_month)::date),
    price_avg_thb_l          numeric(8, 3) not null check (price_avg_thb_l > 0),
    price_eom_thb_l          numeric(8, 3) check (price_eom_thb_l > 0),
    price_min_thb_l          numeric(8, 3) check (price_min_thb_l > 0),
    price_max_thb_l          numeric(8, 3) check (price_max_thb_l > 0),
    n_days                   smallint check (n_days between 1 and 31),
    n_price_changes          smallint check (n_price_changes >= 0),
    main_grade_used          text,
    source_system            text,
    is_partial_month         boolean not null default false,
    flag_source_gap          boolean not null default false,
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    primary key (brand_scope, grade, period_month),
    check (price_min_thb_l is null or price_max_thb_l is null or price_min_thb_l <= price_max_thb_l)
);

create table if not exists obs.enso_monthly (
    index_name               text not null default 'RONI' check (index_name in ('RONI', 'ONI')),
    period_month             date not null check (period_month = date_trunc('month', period_month)::date),
    season                   char(3) not null,
    season_year              smallint not null,
    index_value              numeric(4, 2) not null check (index_value between -5 and 5),
    enso_phase               text generated always as (
                                 case when index_value >= 0.5 then 'El Nino'
                                      when index_value <= -0.5 then 'La Nina'
                                      else 'Neutral' end) stored,
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    primary key (index_name, period_month)
);

create table if not exists obs.rainfall_province_monthly (
    province_code            smallint not null references ref.province (province_code),
    period_month             date not null check (period_month = date_trunc('month', period_month)::date),
    rain_min_mm              numeric(9, 4) check (rain_min_mm >= 0),
    rain_max_mm              numeric(9, 4) check (rain_max_mm >= 0),
    rain_avg_mm              numeric(9, 4) not null check (rain_avg_mm >= 0),
    dataset                  text not null default 'CHIRPS_v2_HDX',
    is_preliminary           boolean not null default false,
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    primary key (province_code, period_month),
    check (rain_min_mm is null or rain_max_mm is null or (rain_min_mm <= rain_avg_mm and rain_avg_mm <= rain_max_mm))
);
create index if not exists ix_rain_period on obs.rainfall_province_monthly (period_month);

create table if not exists obs.rice_production (
    production_id            bigint generated always as identity primary key,
    crop_year_be             smallint not null,
    crop_year_label          text not null check (crop_year_label ~ '^[0-9]{4}/[0-9]{2}$'),
    season                   text not null check (season in ('wet', 'dry')),
    season_name_th           text not null,
    commodity_th             text not null default 'ข้าว',
    geo_level                text not null check (geo_level in ('country', 'province')),
    province_code            smallint references ref.province (province_code),
    item_code                text not null check (item_code in (
                                 'planted_area', 'harvested_area', 'production',
                                 'yield_per_planted_area', 'yield_per_harvested_area')),
    item_name_th             text not null,
    value                    numeric(16, 2) not null check (value >= 0),
    unit                     text not null check (unit in ('rai', 't', 'kg/rai')),
    unit_th                  text not null,
    published_at             date,
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    check ((geo_level = 'country') = (province_code is null)),
    unique nulls not distinct (crop_year_be, season, geo_level, province_code, item_code)
);
create index if not exists ix_rice_prod_province on obs.rice_production (province_code, crop_year_be) where geo_level = 'province';

create table if not exists obs.policy_event (
    policy_id                text primary key check (policy_id ~ '^[A-Z0-9_]+$'),
    country                  text not null check (country in ('India', 'Thailand', 'Vietnam', 'Cambodia', 'Myanmar', 'Other')),
    policy_name              text not null,
    instrument               text not null check (instrument in (
                                 'export_ban', 'export_duty', 'minimum_export_price',
                                 'income_guarantee', 'pledging', 'delay_sale_loan', 'other')),
    rice_scope               text,
    crop_year                text,
    start_date               date not null,
    end_date                 date,
    date_precision           text not null check (date_precision in ('exact', 'month', 'approx')),
    param_value              text,
    param_value_num          numeric,
    param_unit               text,
    source_name              text,
    source_url               text,
    notes                    text,
    status                   text not null check (status in ('ended', 'ongoing', 'announced')),
    verification_status      text not null check (verification_status in ('verified', 'unverified')),
    available_at             date not null,
    retrieved_at             date not null,
    source_file_id           bigint references ops.source_file (file_id),
    ingestion_run_id         bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),
    check (end_date is null or end_date >= start_date)
);
create index if not exists ix_policy_event_dates on obs.policy_event (country, instrument, start_date, end_date);

create table if not exists ml.model_version (
    model_version_id         bigint generated always as identity primary key,
    model_name               text not null,
    version_label            text not null,
    algorithm                text not null check (algorithm in (
                                 'naive_persistence', 'seasonal_naive', 'sarima', 'linear_regression',
                                 'random_forest', 'gradient_boosting', 'river_arf', 'other')),
    target_series_code       text not null references ref.price_series (series_code),
    target_transform         text not null default 'level_nominal'
                             check (target_transform in ('level_nominal', 'level_real_2023', 'log_return', 'pct_change')),
    horizon_months           smallint not null check (horizon_months between 1 and 24),
    training_window          text not null check (training_window in ('expanding', 'recent_3m', 'rolling_12m', 'seasonal', 'other')),
    train_start              date not null,
    train_end                date not null,
    feature_list             text[] not null default '{}',
    hyperparameters          jsonb not null default '{}'::jsonb,
    dataset_snapshot_id      bigint references ops.dataset_snapshot (snapshot_id),
    artifact_bucket          text not null default 'model-artifacts',
    artifact_path            text,
    validation_metrics       jsonb not null default '{}'::jsonb,
    status                   text not null default 'candidate'
                             check (status in ('candidate', 'champion', 'retired', 'rejected')),
    code_version             text,
    created_by_run_id        bigint references ops.ingestion_run (run_id),
    created_at               timestamptz not null default now(),
    promoted_at              timestamptz,
    unique (model_name, version_label),
    check (train_end >= train_start)
);

create unique index if not exists ux_model_one_champion
    on ml.model_version (target_series_code, horizon_months) where status = 'champion';

create table if not exists ml.forecast (
    forecast_id              bigint generated always as identity primary key,
    model_version_id         bigint not null references ml.model_version (model_version_id),
    feature_cutoff_date      date not null,
    target_month             date not null check (target_month = date_trunc('month', target_month)::date),
    horizon_months           smallint not null check (horizon_months between 1 and 24),
    y_pred                   numeric(14, 4) not null,
    pi_lower                 numeric(14, 4),
    pi_upper                 numeric(14, 4),
    pi_level                 numeric(4, 3) check (pi_level > 0 and pi_level < 1),
    was_champion             boolean not null default false,
    is_published             boolean not null default false,
    created_at               timestamptz not null default now(),
    unique (model_version_id, feature_cutoff_date, target_month),
    check (pi_lower is null or pi_upper is null or pi_lower <= pi_upper),
    check (target_month >= date_trunc('month', feature_cutoff_date)::date)
);
create index if not exists ix_forecast_target on ml.forecast (target_month, horizon_months);
create index if not exists ix_forecast_published on ml.forecast (target_month desc) where is_published;

create table if not exists ml.drift_metric (
    drift_id                 bigint generated always as identity primary key,
    model_version_id         bigint references ml.model_version (model_version_id),
    metric_type              text not null check (metric_type in ('psi', 'ks', 'rmse', 'mae', 'mape', 'residual_mean')),
    feature_name             text,
    reference_start          date not null,
    reference_end            date not null,
    current_start            date not null,
    current_end              date not null,
    metric_value             numeric not null,
    threshold                numeric,
    is_triggered             boolean not null default false,
    n_samples                integer check (n_samples >= 0),
    run_id                   bigint references ops.ingestion_run (run_id),
    computed_at              timestamptz not null default now()
);
create index if not exists ix_drift_model_time on ml.drift_metric (model_version_id, computed_at desc);

create table if not exists ml.promotion_decision (
    decision_id              bigint generated always as identity primary key,
    decided_at               timestamptz not null default now(),
    champion_version_id      bigint not null references ml.model_version (model_version_id),
    challenger_version_id    bigint references ml.model_version (model_version_id),
    eval_start               date not null,
    eval_end                 date not null,
    n_eval_months            integer not null check (n_eval_months >= 0),
    champion_rmse            numeric,
    challenger_rmse          numeric,
    delta_rmse_pct           numeric,
    champion_mae             numeric,
    challenger_mae           numeric,
    decision                 text not null check (decision in ('KEEP', 'PROMOTE', 'ROLLBACK')),
    reason                   text,
    decided_by               text not null default current_user
);
create index if not exists ix_promotion_time on ml.promotion_decision (decided_at desc);

create or replace function ops.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

create or replace function ops.capture_row_revision()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_old    jsonb := to_jsonb(old);
    v_new    jsonb := case when tg_op = 'UPDATE' then to_jsonb(new) end;
    v_ignore text[] := array['updated_at', 'created_at', 'retrieved_at', 'ingestion_run_id', 'source_file_id'];
    v_key    jsonb := '{}'::jsonb;
    v_col    text;
begin
    if tg_op = 'UPDATE' and (v_old - v_ignore) = (v_new - v_ignore) then
        return null;
    end if;
    foreach v_col in array tg_argv loop
        v_key := v_key || jsonb_build_object(v_col, v_old -> v_col);
    end loop;
    insert into ops.row_revision (table_schema, table_name, row_key, operation, old_row, new_row, ingestion_run_id)
    values (tg_table_schema, tg_table_name, v_key, left(tg_op, 1), v_old, v_new,
            coalesce((v_new ->> 'ingestion_run_id')::bigint, (v_old ->> 'ingestion_run_id')::bigint));
    return null;
end;
$$;

do $$
declare
    r record;
begin
    for r in
        select * from (values
            ('ref',  'data_source',                 null),
            ('ref',  'price_series',                null),
            ('obs',  'price_monthly',               'series_code,period_month'),
            ('obs',  'price_period_avg',            'series_code,period_code,period_start'),
            ('obs',  'fx_rate_monthly',             'currency_id,period_month'),
            ('obs',  'cpi_monthly',                 'region_code,commodity_code,period_month'),
            ('obs',  'diesel_retail_price_monthly', 'brand_scope,grade,period_month'),
            ('obs',  'enso_monthly',                'index_name,period_month'),
            ('obs',  'rainfall_province_monthly',   'province_code,period_month'),
            ('obs',  'rice_production',             'crop_year_be,season,geo_level,province_code,item_code'),
            ('obs',  'policy_event',                'policy_id')
        ) as t(sch, tbl, pk)
    loop
        execute format('drop trigger if exists trg_set_updated_at on %I.%I', r.sch, r.tbl);
        execute format('create trigger trg_set_updated_at before update on %I.%I
                        for each row execute function ops.set_updated_at()', r.sch, r.tbl);
        if r.pk is not null then
            execute format('drop trigger if exists trg_row_revision on %I.%I', r.sch, r.tbl);
            execute format('create trigger trg_row_revision after update or delete on %I.%I
                            for each row execute function ops.capture_row_revision(%s)',
                           r.sch, r.tbl,
                           (select string_agg(quote_literal(c), ',') from unnest(string_to_array(r.pk, ',')) c));
        end if;
    end loop;
end;
$$;

create or replace function ref.is_team_member()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (select 1 from ref.team_member tm where tm.user_id = (select auth.uid()));
$$;

create or replace function ref.month_add(p_month date, p_months integer, p_day integer default 1)
returns date
language sql
immutable
set search_path = ''
as $$
    select (date_trunc('month', p_month) + make_interval(months => p_months) + make_interval(days => p_day - 1))::date;
$$;

drop view if exists obs.v_export_trade_monthly_latest cascade;
create or replace view obs.v_export_trade_monthly_latest
with (security_invoker = true) as
select distinct on (e.partner_name_th, e.period_month)
       e.partner_name_th, e.is_grand_total, e.period_month, e.month_label_th,
       e.export_value_thb, e.export_quantity_t, e.total_trade_value_thb, e.total_trade_quantity_t,
       e.import_value_thb, e.import_quantity_t, e.average_export_price_thb_per_ton, e.flag_low_export_quantity, e.available_at,
       r.report_id, r.report_year_be, r.product_code, r.product_name_th, r.report_generated_at
from obs.export_trade_monthly e
join obs.trade_report r using (report_id)
order by e.partner_name_th, e.period_month, r.report_generated_at desc, r.report_year_be desc;

create or replace view feat.v_hommali_export_monthly
with (security_invoker = true) as
select x.period_month,
       x.export_quantity_t,
       x.export_value_thb,
       x.average_export_price_thb_per_ton,
       round(x.average_export_price_thb_per_ton / fx.mid_transfer_selling, 2) as average_export_price_usd_per_ton,
       x.available_at,
       x.product_code,
       x.report_year_be
from obs.v_export_trade_monthly_latest x
left join obs.fx_rate_monthly fx
       on fx.currency_id = 'USD' and fx.period_month = x.period_month
where x.is_grand_total
  and (x.export_value_thb is not null or x.export_quantity_t is not null);

create or replace view feat.v_rain_group_monthly
with (security_invoker = true) as
select m.group_code,
       r.period_month,
       round(avg(r.rain_avg_mm), 3)               as rain_avg_mm,
       count(*)                                    as n_provinces,
       bool_or(r.is_preliminary)                   as any_preliminary,
       max(r.available_at)                         as available_at
from ref.province_group_member m
join obs.rainfall_province_monthly r on r.province_code = m.province_code
group by m.group_code, r.period_month
having count(*) = (select count(*) from ref.province_group_member m2 where m2.group_code = m.group_code);

create or replace view feat.v_policy_monthly
with (security_invoker = true) as
with ov as (
    select c.month_start, c.days_in_month, e.policy_id, e.country, e.instrument,
           e.verification_status, e.param_value_num,
           greatest(0, (least(coalesce(e.end_date, c.month_end), c.month_end)
                       - greatest(e.start_date, c.month_start) + 1))::numeric / c.days_in_month as share
    from ref.calendar_month c
    join obs.policy_event e
      on e.start_date <= c.month_end and coalesce(e.end_date, c.month_end) >= c.month_start
),
india_days as (
    select distinct d::date as day
    from obs.policy_event e
    cross join lateral generate_series(e.start_date, coalesce(e.end_date, current_date), interval '1 day') d
    where e.country = 'India'
),
india_share as (
    select date_trunc('month', day)::date as month_start, count(*) as n_days
    from india_days group by 1
)
select c.month_start                                                         as period_month,
       round(coalesce(max(ov.share) filter (where ov.policy_id = 'IN_WHITE_BAN'), 0), 3)  as in_white_ban,
       round(coalesce(max(ov.share) filter (where ov.policy_id = 'IN_BROKEN_BAN'), 0), 3) as in_broken_ban,
       round(coalesce(max(isd.n_days)::numeric / c.days_in_month, 0), 3)                  as in_any_export_restriction,
       round(coalesce(sum(ov.share) filter (where ov.instrument = 'pledging'), 0), 3)      as th_pledging,
       round(coalesce(sum(ov.share) filter (where ov.instrument = 'income_guarantee'), 0), 3) as th_income_guarantee,
       case when bool_or(ov.verification_status = 'unverified') filter (where ov.instrument = 'delay_sale_loan')
            then null
            else round(coalesce(sum(ov.share) filter (where ov.instrument = 'delay_sale_loan'), 0), 3)
       end                                                                    as th_delay_loan,
       count(ov.policy_id) filter (where ov.country = 'India' and ov.share > 0)  as in_restriction_count,
       max(ov.param_value_num) filter (where ov.instrument in ('pledging', 'income_guarantee') and ov.share > 0)
                                                                              as th_hommali_support_price_thb_t
from ref.calendar_month c
left join ov on ov.month_start = c.month_start
left join india_share isd on isd.month_start = c.month_start
where c.month_start between date '2009-01-01' and (date_trunc('year', current_date) + interval '11 months')::date
group by c.month_start, c.days_in_month;

create or replace view feat.v_cpi_deflator_monthly
with (security_invoker = true) as
with h as (
    select period_month, cpi_index, yoy_pct, available_at
    from obs.cpi_monthly
    where region_code = 'TG' and commodity_code = '00000'
)
select period_month,
       cpi_index                                                          as cpi_headline_th,
       yoy_pct                                                            as inflation_headline_yoy_pct,
       round(100 / cpi_index, 6)                                          as deflator_to_2023,
       round(last_value(cpi_index) over w / cpi_index, 6)                as deflator_to_latest,
       last_value(period_month) over w                                    as latest_ref_month,
       available_at
from h
window w as (order by period_month rows between unbounded preceding and unbounded following);

create or replace view feat.v_target_price_monthly
with (security_invoker = true) as
select p.series_code,
       p.period_month,
       p.price                                         as price_nominal_thb_t,
       round(p.price * 100 / d.cpi_headline_th, 2)     as price_real_2023_thb_t,
       d.cpi_headline_th,
       p.available_at,
       s.is_target
from obs.price_monthly p
join ref.price_series s on s.series_code = p.series_code
left join feat.v_cpi_deflator_monthly d on d.period_month = p.period_month
where s.market_level = 'farmgate';

create or replace view feat.v_rice_production_national
with (security_invoker = true) as
select crop_year_be, crop_year_label, season,
       max(value) filter (where item_code = 'planted_area')             as planted_area_rai,
       max(value) filter (where item_code = 'harvested_area')           as harvested_area_rai,
       max(value) filter (where item_code = 'production')               as production_t,
       max(value) filter (where item_code = 'yield_per_planted_area')   as yield_planted_kg_rai,
       max(value) filter (where item_code = 'yield_per_harvested_area') as yield_harvested_kg_rai,
       max(available_at)                                                 as available_at
from obs.rice_production
where geo_level = 'country'
group by crop_year_be, crop_year_label, season;

create or replace function feat.asof_price(p_series text, p_cutoff date)
returns numeric
language sql
stable
set search_path = ''
as $$
    select p.price
    from obs.price_monthly p
    where p.series_code = p_series and p.available_at <= p_cutoff
    order by p.period_month desc
    limit 1;
$$;

drop materialized view if exists feat.mv_feature_monthly;
create materialized view feat.mv_feature_monthly as
with spine as (
    select c.month_start as origin_month,
           ref.month_add(c.month_start, 1) as feature_cutoff_date,
           c.month, c.is_hommali_harvest
    from ref.calendar_month c
    where c.month_start between date '2004-01-01' and date_trunc('month', current_date)::date
),

ex_m as materialized (
    select period_month, export_quantity_t, average_export_price_thb_per_ton, available_at
    from feat.v_hommali_export_monthly
),
rain_m as materialized (
    select group_code, period_month, rain_avg_mm, available_at
    from feat.v_rain_group_monthly where group_code in ('NE20', 'TKR5')
),
prod_m as materialized (
    select * from feat.v_rice_production_national where season = 'wet'
),
pol_m as materialized (
    select * from feat.v_policy_monthly
)
select s.origin_month,
       s.feature_cutoff_date,
       s.month,
       s.is_hommali_harvest,

       y.price                                                  as label_paddy_thb_t,
       round(y.price * 100 / cpi_t.cpi_index, 2)                as label_paddy_real_2023_thb_t,

       yk.price                                                 as paddy_last_known_thb_t,
       yk.period_month                                          as paddy_last_known_month,

       feat.asof_price('DIT_R11055_PADDY_HM',     s.feature_cutoff_date) as dit_paddy_hm_thb_t,
       feat.asof_price('DIT_R11029_HM100_G1',     s.feature_cutoff_date) as dit_hm100_g1_thb_t,

       ex.export_quantity_t                                     as moc_export_qty_t,
       ex.average_export_price_thb_per_ton                      as moc_export_avg_price_thb_t,
       ex.period_month                                          as moc_export_known_month,

       feat.asof_price('ERS_THHM',  s.feature_cutoff_date)      as ers_thhm_usd_t,
       feat.asof_price('VFA_VNJAS', s.feature_cutoff_date)      as vfa_vnjas_usd_t,
       feat.asof_price('ERS_VNJAS', s.feature_cutoff_date)      as ers_vnjas_usd_t,
       feat.asof_price('WB_VN5',    s.feature_cutoff_date)      as wb_vn5_usd_t,
       feat.asof_price('WB_TH5',    s.feature_cutoff_date)      as wb_th5_usd_t,
       feat.asof_price('ERS_IN5',   s.feature_cutoff_date)      as ers_in5_usd_t,
       feat.asof_price('WB_UREA',   s.feature_cutoff_date)      as wb_urea_usd_t,
       feat.asof_price('WB_CRUDE_AVG', s.feature_cutoff_date)   as wb_crude_usd_bbl,

       fx.mid_transfer_selling                                  as thb_usd,
       cpi.cpi_index                                            as cpi_headline_known,
       cpi.period_month                                         as cpi_known_month,
       ds.price_avg_thb_l                                       as diesel_main_ptt_thb_l,

       en.index_value                                           as enso_roni,
       en.period_month                                          as enso_known_month,
       rne.rain_avg_mm                                          as rain_ne20_mm,
       rtk.rain_avg_mm                                          as rain_tkr5_mm,
       rne.period_month                                         as rain_known_month,

       pr.production_t                                          as wet_rice_production_t,
       pr.yield_harvested_kg_rai                                as wet_rice_yield_kg_rai,
       pr.crop_year_label                                       as production_crop_year_known,

       pol.in_white_ban, pol.in_broken_ban, pol.in_any_export_restriction,
       pol.th_pledging, pol.th_income_guarantee, pol.th_delay_loan,
       pol.th_hommali_support_price_thb_t
from spine s
left join obs.price_monthly y
       on y.series_code = (select ps.series_code from ref.price_series ps where ps.is_target) and y.period_month = s.origin_month
left join obs.cpi_monthly cpi_t
       on cpi_t.region_code = 'TG' and cpi_t.commodity_code = '00000' and cpi_t.period_month = s.origin_month
left join lateral (select p.price, p.period_month from obs.price_monthly p
                   where p.series_code = (select ps.series_code from ref.price_series ps where ps.is_target)
                     and p.available_at <= s.feature_cutoff_date
                   order by p.period_month desc limit 1) yk on true
left join lateral (select v.* from ex_m v
                   where v.available_at <= s.feature_cutoff_date
                   order by v.period_month desc limit 1) ex on true
left join lateral (select f.mid_transfer_selling from obs.fx_rate_monthly f
                   where f.currency_id = 'USD' and f.available_at <= s.feature_cutoff_date
                   order by f.period_month desc limit 1) fx on true
left join lateral (select c.cpi_index, c.period_month from obs.cpi_monthly c
                   where c.region_code = 'TG' and c.commodity_code = '00000' and c.available_at <= s.feature_cutoff_date
                   order by c.period_month desc limit 1) cpi on true
left join lateral (select d.price_avg_thb_l from obs.diesel_retail_price_monthly d
                   where d.brand_scope = 'PTT' and d.grade = 'MAIN' and d.available_at <= s.feature_cutoff_date
                   order by d.period_month desc limit 1) ds on true
left join lateral (select e.index_value, e.period_month from obs.enso_monthly e
                   where e.index_name = 'RONI' and e.available_at <= s.feature_cutoff_date
                   order by e.period_month desc limit 1) en on true
left join lateral (select g.rain_avg_mm, g.period_month from rain_m g
                   where g.group_code = 'NE20' and g.available_at <= s.feature_cutoff_date
                   order by g.period_month desc limit 1) rne on true
left join lateral (select g.rain_avg_mm from rain_m g
                   where g.group_code = 'TKR5' and g.available_at <= s.feature_cutoff_date
                   order by g.period_month desc limit 1) rtk on true
left join lateral (select n.* from prod_m n
                   where n.available_at <= s.feature_cutoff_date
                   order by n.crop_year_be desc limit 1) pr on true
left join pol_m pol on pol.period_month = s.origin_month
with no data;

create unique index if not exists ux_mv_feature_monthly on feat.mv_feature_monthly (origin_month);

create or replace function feat.refresh_feature_views()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
    if (select ispopulated from pg_catalog.pg_matviews where schemaname = 'feat' and matviewname = 'mv_feature_monthly') then
        refresh materialized view concurrently feat.mv_feature_monthly;
    else
        refresh materialized view feat.mv_feature_monthly;
    end if;
end;
$$;

create or replace view ml.v_forecast_evaluation
with (security_invoker = true) as
select f.forecast_id, f.model_version_id, m.model_name, m.version_label, m.algorithm, m.training_window,
       f.feature_cutoff_date, f.target_month, f.horizon_months, f.was_champion,
       f.y_pred, a.price as y_actual,
       a.price - f.y_pred                               as error,
       abs(a.price - f.y_pred)                          as abs_error,
       round(abs(a.price - f.y_pred) / a.price * 100, 3) as ape_pct
from ml.forecast f
join ml.model_version m using (model_version_id)
left join obs.price_monthly a
       on a.series_code = m.target_series_code and a.period_month = f.target_month;

create or replace view api.v_paddy_price_history
with (security_invoker = true) as
select t.period_month, t.price_nominal_thb_t, t.price_real_2023_thb_t, t.series_code
from feat.v_target_price_monthly t
join ref.price_series s on s.series_code = t.series_code
where s.is_public;

create or replace view api.v_latest_forecast
with (security_invoker = true) as
select distinct on (f.target_month, f.horizon_months)
       f.target_month, f.horizon_months, f.y_pred, f.pi_lower, f.pi_upper, f.pi_level,
       f.feature_cutoff_date, f.created_at
from ml.forecast f
where f.is_published
order by f.target_month, f.horizon_months, f.feature_cutoff_date desc, f.created_at desc;

do $$
begin
    if not exists (select 1 from pg_roles where rolname = 'pipeline_writer') then
        create role pipeline_writer nologin noinherit;
    end if;
    if not exists (select 1 from pg_roles where rolname = 'analyst_reader') then
        create role analyst_reader nologin noinherit;
    end if;
end;
$$;

revoke all on all tables    in schema ref, ops, obs, feat, ml, api from anon, authenticated;
revoke all on all functions in schema ref, ops, obs, feat, ml, api from anon, authenticated, public;

grant usage on schema ref, obs, feat, ml, api to anon, authenticated;
grant usage on schema ops                       to authenticated;
grant usage on schema ref, ops, obs, feat, ml, api to service_role, pipeline_writer, analyst_reader;

grant select on api.v_paddy_price_history, api.v_latest_forecast to anon, authenticated;
grant select on feat.v_target_price_monthly, feat.v_cpi_deflator_monthly to anon, authenticated;
grant select on ref.price_series, obs.price_monthly, obs.cpi_monthly, ml.forecast to anon, authenticated;
grant execute on function ref.is_team_member() to anon, authenticated;

grant select on all tables in schema ref, obs, ops, ml to authenticated;
grant select on obs.v_export_trade_monthly_latest, feat.v_hommali_export_monthly, feat.v_rain_group_monthly,
                feat.v_policy_monthly, feat.v_rice_production_national, ml.v_forecast_evaluation to authenticated;
revoke select on ref.team_member from anon;

grant select, insert, update, delete on all tables in schema ref, ops, ml to pipeline_writer;
grant select, insert, update on all tables in schema obs to pipeline_writer;
revoke insert, update, delete on ref.team_member from pipeline_writer;
grant select on all tables in schema feat, api to pipeline_writer;
grant usage, select on all sequences in schema ref, obs, ops, ml to pipeline_writer;
grant execute on function feat.refresh_feature_views(), feat.asof_price(text, date), ref.month_add(date, integer, integer)
      to pipeline_writer, analyst_reader;

grant select on all tables in schema ref, obs, ops, feat, ml, api to analyst_reader;

grant all on all tables    in schema ref, ops, obs, feat, ml, api to service_role;
grant all on all sequences in schema ref, ops, obs, ml to service_role;
grant execute on all functions in schema ref, ops, feat to service_role;

alter default privileges in schema ref, obs, ops, ml grant select on tables to analyst_reader;
alter default privileges in schema ref, ops, ml grant select, insert, update, delete on tables to pipeline_writer;
alter default privileges in schema obs grant select, insert, update on tables to pipeline_writer;
alter default privileges in schema ref, obs, ops, ml, feat, api grant all on tables to service_role;

do $$
declare
    t record;
begin
    for t in
        select n.nspname as sch, c.relname as tbl
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
        where c.relkind = 'r' and n.nspname in ('ref', 'ops', 'obs', 'ml')
    loop
        execute format('alter table %I.%I enable row level security', t.sch, t.tbl);

        execute format('drop policy if exists team_read on %I.%I', t.sch, t.tbl);
        execute format('create policy team_read on %I.%I for select to authenticated
                        using ((select ref.is_team_member()))', t.sch, t.tbl);

        execute format('drop policy if exists analyst_read on %I.%I', t.sch, t.tbl);
        execute format('create policy analyst_read on %I.%I for select to analyst_reader using (true)', t.sch, t.tbl);

        execute format('drop policy if exists pipeline_rw on %I.%I', t.sch, t.tbl);
        execute format('create policy pipeline_rw on %I.%I for all to pipeline_writer using (true) with check (true)',
                       t.sch, t.tbl);
    end loop;
end;
$$;

drop policy if exists public_read on ref.price_series;
create policy public_read on ref.price_series
    for select to anon, authenticated
    using (is_public);

drop policy if exists public_read on obs.price_monthly;
create policy public_read on obs.price_monthly
    for select to anon, authenticated
    using (exists (select 1 from ref.price_series s where s.series_code = price_monthly.series_code and s.is_public));

drop policy if exists public_read on obs.cpi_monthly;
create policy public_read on obs.cpi_monthly
    for select to anon, authenticated
    using (region_code = 'TG' and commodity_code = '00000');

drop policy if exists public_read on ml.forecast;
create policy public_read on ml.forecast
    for select to anon, authenticated
    using (is_published);

drop policy if exists team_read on ref.team_member;
drop policy if exists self_read on ref.team_member;
create policy self_read on ref.team_member
    for select to authenticated
    using (user_id = (select auth.uid()));

do $$
begin
    if exists (select 1 from pg_namespace where nspname = 'storage') then
        insert into storage.buckets (id, name, public)
        values ('raw-sources', 'raw-sources', false),
               ('dataset-snapshots', 'dataset-snapshots', false),
               ('model-artifacts', 'model-artifacts', false)
        on conflict (id) do nothing;

        execute 'drop policy if exists team_read_project_buckets on storage.objects';
        execute $p$create policy team_read_project_buckets on storage.objects
                    for select to authenticated
                    using (bucket_id in ('raw-sources', 'dataset-snapshots', 'model-artifacts')
                           and (select ref.is_team_member()))$p$;
    end if;
end;
$$;

insert into ref.data_source (source_code, agency_name_th, agency_name_en, dataset_name, homepage_url, access_method, update_frequency, release_lag_rule, license_note) values
  ('OAE', 'สำนักงานเศรษฐกิจการเกษตร', 'Office of Agricultural Economics', 'Monthly farm-gate price, Hom Mali 105 paddy (PDF table)', 'https://www.oae.go.th', 'file_download', 'monthly', 'available_at = 15th of month t+1 (assumption, confirm with OAE)', null),
  ('OAE_API', 'สำนักงานเศรษฐกิจการเกษตร', 'Office of Agricultural Economics', 'Farm-gate price API agriapi.nabc.go.th', 'https://agriapi.nabc.go.th', 'api', 'monthly', 'available_at = 15th of month t+1 (assumption)', null),
  ('OAE_PROD', 'สำนักงานเศรษฐกิจการเกษตร', 'Office of Agricultural Economics', 'Wet-season rice area/production/yield by province (crop year)', 'https://catalog.oae.go.th', 'file_download', 'annual', 'crop year Y/Y+1 -> 1 Nov of CE year (Y-543+1); data_date 2024-11-01 confirms 2563/64-2566/67', null),
  ('DIT', 'กรมการค้าภายใน', 'Department of Internal Trade', 'Daily wholesale rice prices (pricelist.dit.go.th) aggregated monthly', 'https://pricelist.dit.go.th', 'scrape', 'daily', 'available_at = 1st of month t+1', null),
  ('MOC_TRADE', 'สำนักงานปลัดกระทรวงพาณิชย์ (ศูนย์ ICT) / กรมศุลกากร', 'Ministry of Commerce trade statistics', 'Export by country, product 101010201 Hom Mali 100% (THB, metric ton)', 'https://tradereport.moc.go.th', 'file_download', 'monthly', 'available_at = 15th of month t+2 (report of 15 Nov 2569 contains data to Sep 2569)', null),
  ('BOT', 'ธนาคารแห่งประเทศไทย', 'Bank of Thailand', 'Monthly average exchange rates of commercial banks (BOT API Stat-ExchangeRate)', 'https://gateway.api.bot.or.th', 'api', 'monthly', 'available_at = 1st of month t+1', null),
  ('TPSO', 'สำนักงานนโยบายและยุทธศาสตร์การค้า', 'Trade Policy and Strategy Office', 'CPI-G Open API, base 2023 = 100', 'https://index-api.tpso.go.th', 'api', 'monthly', 'available_at = 8th of month t+1 (createdAt 2025-2026 on 3rd-7th)', null),
  ('EPPO', 'สำนักงานนโยบายและแผนพลังงาน', 'Energy Policy and Planning Office', 'Retail fuel prices (change files + ROP daily report)', 'https://www.eppo.go.th', 'scrape', 'daily', 'available_at = 1st of month t+1', null),
  ('NOAA_CPC', null, 'NOAA Climate Prediction Center', 'Relative Oceanic Nino Index (RONI), 3-month seasons', 'https://www.cpc.ncep.noaa.gov/products/analysis_monitoring/enso/roni/', 'scrape', 'monthly', 'centre month + ~2 months (from file)', null),
  ('CHIRPS_HDX', null, 'UCSB CHC CHIRPS via HDX/WFP', 'Sub-national rainfall (dekadal), aggregated to province-month', 'https://data.humdata.org/dataset/tha-rainfall-subnational', 'file_download', 'monthly', 'available_at = 20th of month t+1 (final CHIRPS); latest month marked preliminary', 'CC BY 4.0 (HDX)'),
  ('USDA_ERS', null, 'USDA Economic Research Service', 'Rice Yearbook export prices (USD/t FOB)', 'https://www.ers.usda.gov/data-products/rice-yearbook', 'file_download', 'monthly', 'from file (1st of month t+1)', null),
  ('VFA', 'Vietnam Food Association', 'Vietnam Food Association', 'World rice prices page (Oryza quotes)', 'https://vietfood.org.vn', 'scrape', 'weekly', 'from file (1st of month t+1)', null),
  ('WORLD_BANK', null, 'World Bank', 'Commodity Price Data (Pink Sheet) monthly', 'https://www.worldbank.org/en/research/commodity-markets', 'file_download', 'monthly', 'available_at = 5th of month t+1 (Pink Sheet release, assumption)', 'CC BY 4.0'),
  ('TEAM_RESEARCH', null, 'Project team', 'Policy events compiled from news / government documents', null, 'manual', 'irregular', 'from file (event start date)', null)
on conflict (source_code) do update set dataset_name = excluded.dataset_name, homepage_url = excluded.homepage_url,
  access_method = excluded.access_method, update_frequency = excluded.update_frequency, release_lag_rule = excluded.release_lag_rule;

insert into ref.calendar_month (month_start, year_ce, month, month_end, days_in_month, month_abbr_th, is_hommali_harvest, oae_crop_year_be)
select d::date,
       extract(year from d)::smallint,
       extract(month from d)::smallint,
       (d + interval '1 month - 1 day')::date,
       extract(day from (d + interval '1 month - 1 day'))::smallint,
       (array['ม.ค.','ก.พ.','มี.ค.','เม.ย.','พ.ค.','มิ.ย.','ก.ค.','ส.ค.','ก.ย.','ต.ค.','พ.ย.','ธ.ค.'])[extract(month from d)::int],
       extract(month from d) in (11, 12),
       (extract(year from d)::int + 543 - case when extract(month from d) < 8 then 1 else 0 end)::smallint
from generate_series(date '1976-01-01', date '2035-12-01', interval '1 month') d
on conflict (month_start) do nothing;

insert into ref.province (province_code, name_th) values
  (10, 'กรุงเทพมหานคร'),
  (11, 'สมุทรปราการ'),
  (12, 'นนทบุรี'),
  (13, 'ปทุมธานี'),
  (14, 'พระนครศรีอยุธยา'),
  (15, 'อ่างทอง'),
  (16, 'ลพบุรี'),
  (17, 'สิงห์บุรี'),
  (18, 'ชัยนาท'),
  (19, 'สระบุรี'),
  (20, 'ชลบุรี'),
  (21, 'ระยอง'),
  (22, 'จันทบุรี'),
  (23, 'ตราด'),
  (24, 'ฉะเชิงเทรา'),
  (25, 'ปราจีนบุรี'),
  (26, 'นครนายก'),
  (27, 'สระแก้ว'),
  (30, 'นครราชสีมา'),
  (31, 'บุรีรัมย์'),
  (32, 'สุรินทร์'),
  (33, 'ศรีสะเกษ'),
  (34, 'อุบลราชธานี'),
  (35, 'ยโสธร'),
  (36, 'ชัยภูมิ'),
  (37, 'อำนาจเจริญ'),
  (38, 'บึงกาฬ'),
  (39, 'หนองบัวลำภู'),
  (40, 'ขอนแก่น'),
  (41, 'อุดรธานี'),
  (42, 'เลย'),
  (43, 'หนองคาย'),
  (44, 'มหาสารคาม'),
  (45, 'ร้อยเอ็ด'),
  (46, 'กาฬสินธุ์'),
  (47, 'สกลนคร'),
  (48, 'นครพนม'),
  (49, 'มุกดาหาร'),
  (50, 'เชียงใหม่'),
  (51, 'ลำพูน'),
  (52, 'ลำปาง'),
  (53, 'อุตรดิตถ์'),
  (54, 'แพร่'),
  (55, 'น่าน'),
  (56, 'พะเยา'),
  (57, 'เชียงราย'),
  (58, 'แม่ฮ่องสอน'),
  (60, 'นครสวรรค์'),
  (61, 'อุทัยธานี'),
  (62, 'กำแพงเพชร'),
  (63, 'ตาก'),
  (64, 'สุโขทัย'),
  (65, 'พิษณุโลก'),
  (66, 'พิจิตร'),
  (67, 'เพชรบูรณ์'),
  (70, 'ราชบุรี'),
  (71, 'กาญจนบุรี'),
  (72, 'สุพรรณบุรี'),
  (73, 'นครปฐม'),
  (74, 'สมุทรสาคร'),
  (75, 'สมุทรสงคราม'),
  (76, 'เพชรบุรี'),
  (77, 'ประจวบคีรีขันธ์'),
  (80, 'นครศรีธรรมราช'),
  (81, 'กระบี่'),
  (82, 'พังงา'),
  (83, 'ภูเก็ต'),
  (84, 'สุราษฎร์ธานี'),
  (85, 'ระนอง'),
  (86, 'ชุมพร'),
  (90, 'สงขลา'),
  (91, 'สตูล'),
  (92, 'ตรัง'),
  (93, 'พัทลุง'),
  (94, 'ปัตตานี'),
  (95, 'ยะลา'),
  (96, 'นราธิวาส')
on conflict (province_code) do update set name_th = excluded.name_th;

insert into ref.province_group (group_code, name_th, name_en, notes) values
  ('NE20', 'ภาคตะวันออกเฉียงเหนือ 20 จังหวัด', 'Northeast (20 provinces, codes 30-49)', 'rain_ne_mm in data dictionary'),
  ('TKR5', 'ทุ่งกุลาร้องไห้ 5 จังหวัด', 'Thung Kula Ronghai (Roi Et, Surin, Si Sa Ket, Maha Sarakham, Yasothon)', 'rain_tkr_mm in data dictionary')
on conflict (group_code) do nothing;
insert into ref.province_group_member (group_code, province_code) values
  ('NE20', 30),
  ('NE20', 31),
  ('NE20', 32),
  ('NE20', 33),
  ('NE20', 34),
  ('NE20', 35),
  ('NE20', 36),
  ('NE20', 37),
  ('NE20', 38),
  ('NE20', 39),
  ('NE20', 40),
  ('NE20', 41),
  ('NE20', 42),
  ('NE20', 43),
  ('NE20', 44),
  ('NE20', 45),
  ('NE20', 46),
  ('NE20', 47),
  ('NE20', 48),
  ('NE20', 49),
  ('TKR5', 45),
  ('TKR5', 32),
  ('TKR5', 33),
  ('TKR5', 44),
  ('TKR5', 35)
on conflict do nothing;

insert into ref.currency (currency_id, name_th, name_en, quote_units) values
  ('AUD', 'ออสเตรเลีย : ดอลลาร์ (AUD)', 'AUSTRALIA : DOLLAR (AUD)', 1),
  ('BND', 'บรูไนดารุสซาลาม : ดอลลาร์ (BND)', 'BRUNEI : DOLLAR (BND)', 1),
  ('CAD', 'แคนาดา : ดอลลาร์ (CAD)', 'CANADA : DOLLAR (CAD)', 1),
  ('CHF', 'สวิสเซอร์แลนด์ : ฟรังก์ (CHF)', 'SWITZERLAND : FRANC (CHF)', 1),
  ('CNY', 'จีน : หยวน เรนมินบิ (CNY)', 'CHINA : YUAN RENMINBI (CNY)', 1),
  ('DKK', 'เดนมาร์ก : โครน (DKK)', 'DENMARK : KRONE (DKK)', 1),
  ('EUR', 'ยูโรโซน : ยูโร (EUR)', 'EURO ZONE : EURO (EUR)', 1),
  ('GBP', 'อังกฤษ : ปอนด์สเตอร์ลิง (GBP)', 'UNITED KINGDOM : POUND STERING (GBP)', 1),
  ('HKD', 'ฮ่องกง : ดอลลาร์ (HKD)', 'HONG KONG : DOLLAR (HKD)', 1),
  ('IDR', 'อินโดนิเซีย : รูเปีย (1,000 รูเปีย) (IDR)', 'INDONESIA : RUPIAH (1,000 RUPIAH) (IDR)', 1000),
  ('INR', 'อินเดีย : รูปี (INR)', 'INDIA : RUPEE (INR)', 1),
  ('JPY', 'ญี่ปุ่น : เยน (100 เยน) (JPY)', 'JAPAN : YEN (100 YEN) (JPY)', 100),
  ('MYR', 'มาเลเซีย : ริงกิต (MYR)', 'MALAYSIA : RINGGIT (MYR)', 1),
  ('NOK', 'นอร์เวย์ : โครน (NOK)', 'NORWAY : KRONE (NOK)', 1),
  ('NZD', 'นิวซีแลนด์ : ดอลลาร์ (NZD)', 'NEW ZEALAND : DOLLAR (NZD)', 1),
  ('PHP', 'ฟิลิปปินส์ : เปโซ (PHP)', 'PHILIPPINES : PESO (PHP)', 1),
  ('SEK', 'สวีเดน : โครนา (SEK)', 'SWEDEN : KRONA (SEK)', 1),
  ('SGD', 'สิงคโปร์ : ดอลลาร์ (SGD)', 'SINGAPORE : DOLLAR (SGD)', 1),
  ('USD', 'สหรัฐอเมริกา : ดอลลาร์ (USD)', 'USA : DOLLAR (USD)', 1)
on conflict (currency_id) do update set name_th = excluded.name_th, name_en = excluded.name_en, quote_units = excluded.quote_units;

insert into ref.cpi_region (region_code, name_th, name_en) values
  ('TG', 'ดัชนีราคาผู้บริโภคทั่วไปของ ประเทศ', 'Whole Kingdom'),
  ('10', 'ดัชนีราคาผู้บริโภคทั่วไปของ กรุงเทพปริมณฑล', 'Bangkok & vicinity'),
  ('CC', 'ดัชนีราคาผู้บริโภคทั่วไปของ ภาคกลาง', 'Central'),
  ('NN', 'ดัชนีราคาผู้บริโภคทั่วไปของ ภาคเหนือ', 'North'),
  ('EE', 'ดัชนีราคาผู้บริโภคทั่วไปของ ภาค ตอ./น.', 'Northeast'),
  ('SS', 'ดัชนีราคาผู้บริโภคทั่วไปของ ภาคใต้', 'South')
on conflict (region_code) do nothing;
insert into ref.cpi_commodity (commodity_code, name_th, level, parent_code, is_analytical_group) values
  ('00000', 'รวมทุกรายการ', 1, null, false),
  ('10000', 'หมวดอาหารและเครื่องดื่มไม่มีแอลกอฮอล์', 1, null, false),
  ('11000', 'อาหารปรุงที่บ้าน', 2, '10000', false),
  ('11100', 'ข้าว แป้งและผลิตภัณฑ์จากแป้ง', 3, '11000', false),
  ('11110', 'ข้าว', 3, '11100', false),
  ('90000', 'กลุ่มอาหารสดและพลังงาน', 1, null, true),
  ('91000', 'อาหารสด', 2, null, true),
  ('92000', 'พลังงาน', 2, null, true),
  ('93000', 'ดัชนีราคาผู้บริโภคพื้นฐาน', 2, null, true)
on conflict (commodity_code) do nothing;

insert into ref.price_series (series_code, source_code, source_series_id, description_th, description_en, commodity, product_grade, country, market_level, currency, unit, unit_conversion_note, is_target, is_public) values
  ('OAE_HM105_PADDY_FARMGATE', 'OAE', 'PDF ราคาข้าวเปลือกเจ้าหอมมะลิ 105', 'ราคาข้าวเปลือกเจ้าหอมมะลิ 105 ที่เกษตรกรขายได้ ณ ไร่นา ทั้งประเทศ', 'Hom Mali 105 paddy, farm-gate, national (OAE PDF table; reference series, not the target since v2)', 'rice', 'Hom Mali 105 paddy', 'Thailand', 'farmgate', 'THB', 'THB/t', null, false, false),
  ('OAE_API_HM_PADDY_FARMGATE', 'OAE_API', 'agriapi TH00 ข้าวเปลือกเจ้าหอมมะลิ ความชื้น 15%', 'ราคาข้าวเปลือกเจ้าหอมมะลิ ความชื้น 15% ณ ไร่นา (API)', 'Hom Mali paddy 15% moisture, farm-gate, national (TARGET since v2; OAE API vintage of dataset v1)', 'rice', 'Hom Mali paddy 15%', 'Thailand', 'farmgate', 'THB', 'THB/t', null, true, true),
  ('DIT_R11029_HM100_G1', 'DIT', 'R11029', 'ข้าวหอมมะลิ 100% ชั้น 1', 'Hom Mali 100% grade 1 milled, wholesale Bangkok', 'rice', 'Hom Mali 100% G1', 'Thailand', 'wholesale', 'THB', 'THB/t', 'source unit THB/100 kg x 10', false, false),
  ('DIT_R11031_HM100_G2', 'DIT', 'R11031', 'ข้าวหอมมะลิ 100% ชั้น 2', 'Hom Mali 100% grade 2 milled, wholesale Bangkok', 'rice', 'Hom Mali 100% G2', 'Thailand', 'wholesale', 'THB', 'THB/t', 'source unit THB/100 kg x 10', false, false),
  ('DIT_R11055_PADDY_HM', 'DIT', 'R11055', 'ข้าวเปลือกหอมมะลิ', 'Hom Mali paddy, wholesale', 'rice', 'Hom Mali paddy', 'Thailand', 'wholesale', 'THB', 'THB/t', null, false, false),
  ('DIT_R11056_PADDY_HM_OUTSIDE', 'DIT', 'R11056', 'ข้าวเปลือกหอมมะลินอกพื้นที่', 'Hom Mali paddy grown outside GI area, wholesale', 'rice', 'Hom Mali paddy (outside area)', 'Thailand', 'wholesale', 'THB', 'THB/t', null, false, false),
  ('ERS_IN5', 'USDA_ERS', 'IN5', null, 'India White 5% broken (non-basmati), export FOB (ERS)', 'rice', 'White 5% broken (non-basmati)', 'India', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('ERS_IN5PB', 'USDA_ERS', 'IN5PB', null, 'India Parboiled 5%, export FOB (ERS)', 'rice', 'Parboiled 5%', 'India', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('ERS_INBAS', 'USDA_ERS', 'INBAS', null, 'India Pusa Basmati, export FOB (ERS)', 'rice', 'Pusa Basmati', 'India', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('ERS_THHM', 'USDA_ERS', 'THHM', null, 'Thailand Hom Mali / Fragrant (reference), export FOB (ERS)', 'rice', 'Hom Mali / Fragrant (reference)', 'Thailand', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('ERS_VN5', 'USDA_ERS', 'VN5', null, 'Vietnam White 5% broken, export FOB (ERS)', 'rice', 'White 5% broken', 'Vietnam', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('ERS_VNJAS', 'USDA_ERS', 'VNJAS', null, 'Vietnam Jasmine (aromatic), export FOB (ERS)', 'rice', 'Jasmine (aromatic)', 'Vietnam', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('VFA_IN5', 'VFA', 'IN5', null, 'India White 5% broken (non-basmati), export FOB (VFA)', 'rice', 'White 5% broken (non-basmati)', 'India', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('VFA_IN5PB', 'VFA', 'IN5PB', null, 'India Parboiled 5%, export FOB (VFA)', 'rice', 'Parboiled 5%', 'India', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('VFA_THHM', 'VFA', 'THHM', null, 'Thailand Hom Mali / Fragrant (reference), export FOB (VFA)', 'rice', 'Hom Mali / Fragrant (reference)', 'Thailand', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('VFA_VN5', 'VFA', 'VN5', null, 'Vietnam White 5% broken, export FOB (VFA)', 'rice', 'White 5% broken', 'Vietnam', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('VFA_VNJAS', 'VFA', 'VNJAS', null, 'Vietnam Jasmine (aromatic), export FOB (VFA)', 'rice', 'Jasmine (aromatic)', 'Vietnam', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('VFA_VNFRAG', 'VFA', 'VNFRAG', null, 'Vietnam Fragrant 5% broken, export FOB (VFA)', 'rice', 'Fragrant 5% broken', 'Vietnam', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('WB_VN5', 'WORLD_BANK', 'Rice, Viet Namese 5%', null, 'Vietnam rice 5% broken (World Bank Pink Sheet)', 'rice', 'White 5% broken', 'Vietnam', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('WB_TH5', 'WORLD_BANK', 'Rice, Thai 5%', null, 'Thai rice 5% broken (World Bank Pink Sheet)', 'rice', 'White 5% broken', 'Thailand', 'export_fob', 'USD', 'USD/t', null, false, false),
  ('WB_UREA', 'WORLD_BANK', 'Urea', null, 'Urea (World Bank Pink Sheet)', 'fertilizer', 'Urea', 'World', 'world_reference', 'USD', 'USD/t', null, false, false),
  ('WB_CRUDE_AVG', 'WORLD_BANK', 'Crude oil, average', null, 'Crude oil average of Brent, Dubai, WTI (World Bank Pink Sheet)', 'crude_oil', 'Average', 'World', 'world_reference', 'USD', 'USD/bbl', null, false, false)
on conflict (series_code) do update set description_en = excluded.description_en, unit_conversion_note = excluded.unit_conversion_note,
  is_target = excluded.is_target, is_public = excluded.is_public;

begin;

create or replace function feat.asof_month(p_series text, p_cutoff date)
returns date
language sql
stable
set search_path = ''
as $$
    select p.period_month
    from obs.price_monthly p
    where p.series_code = p_series and p.available_at <= p_cutoff
    order by p.period_month desc
    limit 1;
$$;

drop materialized view if exists feat.mv_feature_monthly;

create materialized view feat.mv_feature_monthly as
with spine as (
    select c.month_start as origin_month,
           ref.month_add(c.month_start, 1) as feature_cutoff_date,
           c.month, c.is_hommali_harvest
    from ref.calendar_month c
    where c.month_start >= date '2004-01-01'

      and c.month_start <= (select ref.month_add(max(p.period_month), 1) from obs.price_monthly p
                            where p.series_code = (select ps.series_code from ref.price_series ps where ps.is_target))
),

ex_m as materialized (
    select period_month, export_quantity_t, average_export_price_thb_per_ton, available_at
    from feat.v_hommali_export_monthly
),
rain_m as materialized (
    select group_code, period_month, rain_avg_mm, available_at
    from feat.v_rain_group_monthly where group_code in ('NE20', 'TKR5')
),
prod_m as materialized (
    select * from feat.v_rice_production_national where season = 'wet'
),
pol_m as materialized (
    select * from feat.v_policy_monthly
)
select s.origin_month,
       s.feature_cutoff_date,
       s.month,
       s.is_hommali_harvest,

       y.price                                                  as label_paddy_thb_t,
       y.available_at                                           as label_available_at,
       round(y.price * 100 / cpi_t.cpi_index, 2)                as label_paddy_real_2023_thb_t,

       yk.price                                                 as paddy_last_known_thb_t,
       yk.period_month                                          as paddy_last_known_month,

       feat.asof_price('DIT_R11055_PADDY_HM',     s.feature_cutoff_date) as dit_paddy_hm_thb_t,
       feat.asof_price('DIT_R11029_HM100_G1',     s.feature_cutoff_date) as dit_hm100_g1_thb_t,

       ex.export_quantity_t                                     as moc_export_qty_t,
       ex.average_export_price_thb_per_ton                      as moc_export_avg_price_thb_t,
       ex.period_month                                          as moc_export_known_month,

       feat.asof_price('ERS_THHM',  s.feature_cutoff_date)      as ers_thhm_usd_t,
       feat.asof_month('ERS_THHM',  s.feature_cutoff_date)      as ers_thhm_known_month,
       feat.asof_price('VFA_VNJAS', s.feature_cutoff_date)      as vfa_vnjas_usd_t,
       feat.asof_price('ERS_VNJAS', s.feature_cutoff_date)      as ers_vnjas_usd_t,
       feat.asof_month('ERS_VNJAS', s.feature_cutoff_date)      as ers_vnjas_known_month,
       feat.asof_price('WB_VN5',    s.feature_cutoff_date)      as wb_vn5_usd_t,
       feat.asof_price('WB_TH5',    s.feature_cutoff_date)      as wb_th5_usd_t,
       feat.asof_month('WB_TH5',    s.feature_cutoff_date)      as wb_th5_known_month,
       feat.asof_price('ERS_IN5',   s.feature_cutoff_date)      as ers_in5_usd_t,
       feat.asof_month('ERS_IN5',   s.feature_cutoff_date)      as ers_in5_known_month,
       feat.asof_price('WB_UREA',   s.feature_cutoff_date)      as wb_urea_usd_t,
       feat.asof_price('WB_CRUDE_AVG', s.feature_cutoff_date)   as wb_crude_usd_bbl,

       fx.mid_transfer_selling                                  as thb_usd,
       cpi.cpi_index                                            as cpi_headline_known,
       cpi.period_month                                         as cpi_known_month,
       ds.price_avg_thb_l                                       as diesel_main_ptt_thb_l,

       en.index_value                                           as enso_roni,
       en.period_month                                          as enso_known_month,
       rne.rain_avg_mm                                          as rain_ne20_mm,
       rtk.rain_avg_mm                                          as rain_tkr5_mm,
       rne.period_month                                         as rain_known_month,

       pr.production_t                                          as wet_rice_production_t,
       pr.yield_harvested_kg_rai                                as wet_rice_yield_kg_rai,
       pr.crop_year_label                                       as production_crop_year_known,

       pol.in_white_ban, pol.in_broken_ban, pol.in_any_export_restriction,
       pol.th_pledging, pol.th_income_guarantee, pol.th_delay_loan,
       pol.th_hommali_support_price_thb_t
from spine s
left join obs.price_monthly y
       on y.series_code = (select ps.series_code from ref.price_series ps where ps.is_target) and y.period_month = s.origin_month
left join obs.cpi_monthly cpi_t
       on cpi_t.region_code = 'TG' and cpi_t.commodity_code = '00000' and cpi_t.period_month = s.origin_month
left join lateral (select p.price, p.period_month from obs.price_monthly p
                   where p.series_code = (select ps.series_code from ref.price_series ps where ps.is_target)
                     and p.available_at <= s.feature_cutoff_date
                   order by p.period_month desc limit 1) yk on true
left join lateral (select v.* from ex_m v
                   where v.available_at <= s.feature_cutoff_date
                   order by v.period_month desc limit 1) ex on true
left join lateral (select f.mid_transfer_selling from obs.fx_rate_monthly f
                   where f.currency_id = 'USD' and f.available_at <= s.feature_cutoff_date
                   order by f.period_month desc limit 1) fx on true
left join lateral (select c.cpi_index, c.period_month from obs.cpi_monthly c
                   where c.region_code = 'TG' and c.commodity_code = '00000' and c.available_at <= s.feature_cutoff_date
                   order by c.period_month desc limit 1) cpi on true
left join lateral (select d.price_avg_thb_l from obs.diesel_retail_price_monthly d
                   where d.brand_scope = 'PTT' and d.grade = 'MAIN' and d.available_at <= s.feature_cutoff_date
                   order by d.period_month desc limit 1) ds on true
left join lateral (select e.index_value, e.period_month from obs.enso_monthly e
                   where e.index_name = 'RONI' and e.available_at <= s.feature_cutoff_date
                   order by e.period_month desc limit 1) en on true
left join lateral (select g.rain_avg_mm, g.period_month from rain_m g
                   where g.group_code = 'NE20' and g.available_at <= s.feature_cutoff_date
                   order by g.period_month desc limit 1) rne on true
left join lateral (select g.rain_avg_mm from rain_m g
                   where g.group_code = 'TKR5' and g.available_at <= s.feature_cutoff_date
                   order by g.period_month desc limit 1) rtk on true
left join lateral (select n.* from prod_m n
                   where n.available_at <= s.feature_cutoff_date
                   order by n.crop_year_be desc limit 1) pr on true
left join pol_m pol on pol.period_month = s.origin_month
with no data;

create unique index if not exists ux_mv_feature_monthly on feat.mv_feature_monthly (origin_month);
refresh materialized view feat.mv_feature_monthly;

create table if not exists ml.simulation_run (
    sim_run_id               bigint generated always as identity primary key,
    run_name                 text not null unique,
    description              text,
    target_series_code       text not null references ref.price_series (series_code),
    warmup_start             date not null,
    sim_start                date not null,
    sim_end                  date not null,
    step_unit                text not null default 'month' check (step_unit = 'month'),
    feature_list             text[] not null default '{}',
    detector_config          jsonb not null default '{}'::jsonb,
    reaction_policy          text not null default 'none'
                             check (reaction_policy in ('none', 'alert_only', 'shadow_on_warning',
                                                        'shrink_window', 'reset', 'ensemble_reweight')),
    qtm_alpha                numeric check (qtm_alpha between 0 and 1),
    qtm_beta                 numeric check (qtm_beta  between 0 and 1),
    qtm_gamma                numeric check (qtm_gamma between 0 and 1),
    random_seed              integer,
    dataset_snapshot_id      bigint references ops.dataset_snapshot (snapshot_id),
    code_version             text,
    status                   text not null default 'planned'
                             check (status in ('planned', 'running', 'completed', 'failed', 'aborted')),
    started_at               timestamptz,
    finished_at              timestamptz,
    created_by               text not null default current_user,
    created_at               timestamptz not null default now(),
    notes                    text,
    check (sim_start = date_trunc('month', sim_start)::date),
    check (sim_end   = date_trunc('month', sim_end)::date),
    check (warmup_start = date_trunc('month', warmup_start)::date),
    check (warmup_start < sim_start and sim_start <= sim_end),
    check ((qtm_alpha is null and qtm_beta is null and qtm_gamma is null)
           or abs(coalesce(qtm_alpha, 0) + coalesce(qtm_beta, 0) + coalesce(qtm_gamma, 0) - 1) < 1e-9)
);

alter table ml.model_version add column if not exists learning_mode text not null default 'batch';
alter table ml.model_version add column if not exists sim_run_id bigint references ml.simulation_run (sim_run_id);
alter table ml.model_version drop constraint if exists model_version_learning_mode_check;
alter table ml.model_version add constraint model_version_learning_mode_check
    check (learning_mode in ('batch', 'online', 'hybrid'));

alter table ml.model_version drop constraint if exists model_version_algorithm_check;
alter table ml.model_version add constraint model_version_algorithm_check check (algorithm in (
    'naive_persistence', 'seasonal_naive', 'sarima', 'linear_regression',
    'random_forest', 'gradient_boosting', 'river_arf',
    'river_linear', 'river_pa', 'river_hoeffding_tree', 'river_knn', 'river_snarimax', 'sgd_regressor',
    'other'));

alter table ml.model_version drop constraint if exists model_version_training_window_check;
alter table ml.model_version add constraint model_version_training_window_check check (training_window in (
    'expanding', 'recent_3m', 'rolling_12m', 'seasonal', 'online', 'adwin', 'other'));

do $$
declare c record;
begin
    for c in
        select conname from pg_constraint
        where conrelid = 'ml.forecast'::regclass and contype = 'c'
          and pg_get_constraintdef(oid) like '%date_trunc%feature_cutoff_date%'
    loop
        execute format('alter table ml.forecast drop constraint %I', c.conname);
    end loop;
end;
$$;
alter table ml.forecast add constraint forecast_target_not_before_origin
    check (target_month >= (date_trunc('month', feature_cutoff_date) - interval '1 month')::date);

alter table ml.forecast add column if not exists sim_run_id bigint references ml.simulation_run (sim_run_id);
alter table ml.forecast drop constraint if exists forecast_model_version_id_feature_cutoff_date_target_month_key;
create unique index if not exists ux_forecast_run_model_cutoff_target
    on ml.forecast (sim_run_id, model_version_id, feature_cutoff_date, target_month) nulls not distinct;
create index if not exists ix_forecast_sim_run on ml.forecast (sim_run_id, feature_cutoff_date) where sim_run_id is not null;
alter table ml.forecast drop constraint if exists forecast_sim_not_published;
alter table ml.forecast add constraint forecast_sim_not_published
    check (sim_run_id is null or not is_published);

create or replace view api.v_latest_forecast
with (security_invoker = true) as
select distinct on (f.target_month, f.horizon_months)
       f.target_month, f.horizon_months, f.y_pred, f.pi_lower, f.pi_upper, f.pi_level,
       f.feature_cutoff_date, f.created_at
from ml.forecast f
where f.is_published and f.sim_run_id is null
order by f.target_month, f.horizon_months, f.feature_cutoff_date desc, f.created_at desc;

create table if not exists ml.model_checkpoint (
    checkpoint_id            bigint generated always as identity primary key,
    sim_run_id               bigint not null references ml.simulation_run (sim_run_id),
    model_version_id         bigint not null references ml.model_version (model_version_id),
    step_cutoff_date         date not null check (step_cutoff_date = date_trunc('month', step_cutoff_date)::date),
    reason                   text not null check (reason in ('warmup_end', 'periodic', 'pre_reaction', 'post_reaction', 'final')),
    n_learned                integer not null check (n_learned >= 0),
    last_learned_origin      date,
    artifact_bucket          text not null default 'model-artifacts',
    artifact_path            text,
    metrics                  jsonb not null default '{}'::jsonb,
    created_at               timestamptz not null default now(),
    unique (sim_run_id, model_version_id, step_cutoff_date, reason)
);

create table if not exists ml.drift_event (
    drift_event_id           bigint generated always as identity primary key,
    sim_run_id               bigint references ml.simulation_run (sim_run_id),
    model_version_id         bigint references ml.model_version (model_version_id),
    detector                 text not null check (detector in ('adwin', 'ddm', 'eddm', 'page_hinkley', 'cusum', 'ks', 'psi')),
    signal                   text not null check (signal in ('abs_error', 'abs_pct_error', 'sq_error', 'error_01',
                                                              'feature', 'prediction')),
    feature_name             text,
    step_cutoff_date         date not null,
    observed_origin          date,
    state                    text not null check (state in ('warning', 'drift')),
    statistic_value          numeric,
    threshold                numeric,
    detector_params          jsonb not null default '{}'::jsonb,
    action                   text not null default 'none'
                             check (action in ('none', 'alert', 'shadow_train', 'shrink_window', 'reset',
                                               'ensemble_reweight', 'rollback')),
    model_version_before     bigint references ml.model_version (model_version_id),
    model_version_after      bigint references ml.model_version (model_version_id),
    checkpoint_before_id     bigint references ml.model_checkpoint (checkpoint_id),
    notes                    text,
    created_at               timestamptz not null default now(),
    check (signal <> 'feature' or feature_name is not null)
);
create unique index if not exists ux_drift_event_once
    on ml.drift_event (sim_run_id, detector, signal, coalesce(feature_name, ''), step_cutoff_date, state) nulls not distinct;

alter table ml.drift_metric add column if not exists sim_run_id bigint references ml.simulation_run (sim_run_id);
alter table ml.drift_metric drop constraint if exists drift_metric_metric_type_check;
alter table ml.drift_metric add constraint drift_metric_metric_type_check check (metric_type in (
    'psi', 'ks', 'rmse', 'mae', 'mape', 'residual_mean',
    'adwin_width', 'adwin_mean', 'ddm_p_s', 'eddm_ratio', 'page_hinkley', 'cusum'));

create or replace function feat.features_as_of(p_sim_date date)
returns table (
    origin_month        date,
    feature_cutoff_date date,
    label_available_at  date,
    label_known         boolean,
    y                   numeric,
    y_real_2023         numeric,
    x                   jsonb,
    age_m               jsonb
)
language sql
stable
set search_path = ''
as $$
    select m.origin_month,
           m.feature_cutoff_date,
           case when m.label_available_at <= p_sim_date then m.label_available_at end,
           coalesce(m.label_available_at <= p_sim_date, false),
           case when m.label_available_at <= p_sim_date then m.label_paddy_thb_t end,
           case when m.label_available_at <= p_sim_date then m.label_paddy_real_2023_thb_t end,
           to_jsonb(m) - array['origin_month', 'feature_cutoff_date', 'label_available_at',
                               'label_paddy_thb_t', 'label_paddy_real_2023_thb_t'],
           (select coalesce(jsonb_object_agg(replace(e.key, '_known_month', '_age_m'),
                       ((extract(year from m.feature_cutoff_date) - extract(year from e.value::date)) * 12
                        + extract(month from m.feature_cutoff_date) - extract(month from e.value::date))::int), '{}'::jsonb)
            from jsonb_each_text(to_jsonb(m)) e
            where e.key like '%\_known_month' and e.value is not null)
    from feat.mv_feature_monthly m
    where m.feature_cutoff_date <= p_sim_date
    order by m.origin_month;
$$;

create or replace function ml.sim_steps(p_sim_run_id bigint)
returns table (
    step_no         integer,
    step_cutoff     date,
    predict_origin  date,
    learn_origins   date[]
)
language sql
stable
set search_path = ''
as $$
    with r as (
        select * from ml.simulation_run where sim_run_id = p_sim_run_id
    ),
    steps as (
        select row_number() over (order by g)::int as step_no, g::date as step_cutoff
        from r, generate_series(r.sim_start, r.sim_end, interval '1 month') g
    )
    select 0, r.sim_start, null::date,
           array(select m.origin_month from feat.mv_feature_monthly m
                 where m.label_available_at <= r.sim_start and m.origin_month >= r.warmup_start
                 order by m.origin_month)
    from r
    union all
    select s.step_no, s.step_cutoff,
           (s.step_cutoff - interval '1 month')::date,
           array(select m.origin_month from feat.mv_feature_monthly m, r
                 where m.label_available_at >  greatest((s.step_cutoff - interval '1 month')::date, r.sim_start)
                   and m.label_available_at <= s.step_cutoff
                   and m.origin_month >= r.warmup_start
                 order by m.origin_month)
    from steps s
    order by 1;
$$;

create or replace view ml.v_forecast_evaluation
with (security_invoker = true) as
select f.forecast_id, f.model_version_id, m.model_name, m.version_label, m.algorithm, m.training_window,
       f.feature_cutoff_date, f.target_month, f.horizon_months, f.was_champion,
       f.y_pred, a.price as y_actual,
       a.price - f.y_pred                               as error,
       abs(a.price - f.y_pred)                          as abs_error,
       round(abs(a.price - f.y_pred) / a.price * 100, 3) as ape_pct,
       f.sim_run_id,
       a.available_at                                   as label_available_at
from ml.forecast f
join ml.model_version m using (model_version_id)
left join obs.price_monthly a
       on a.series_code = m.target_series_code and a.period_month = f.target_month;

create or replace view ml.v_sim_error_stream
with (security_invoker = true) as
select e.sim_run_id, r.run_name, e.model_version_id, e.model_name, e.version_label, e.algorithm,
       e.feature_cutoff_date as predicted_at, e.target_month, e.y_pred, e.y_actual,
       e.error, e.abs_error, e.ape_pct, e.label_available_at,
       (date_trunc('month', (e.label_available_at - 1)::timestamp) + interval '1 month')::date as label_seen_at_step
from ml.v_forecast_evaluation e
join ml.simulation_run r using (sim_run_id)
where e.y_actual is not null;

create or replace view ml.v_sim_run_summary
with (security_invoker = true) as
select s.sim_run_id, s.run_name, s.model_version_id, s.model_name, s.version_label, s.algorithm,
       count(*)                                         as n_scored,
       min(s.target_month)                              as first_target,
       max(s.target_month)                              as last_target,
       round(avg(s.abs_error), 2)                       as mae,
       round(sqrt(avg(s.error * s.error)), 2)           as rmse,
       round(avg(s.ape_pct), 3)                         as mape_pct,
       (select count(*) from ml.drift_event d
        where d.sim_run_id = s.sim_run_id and d.model_version_id = s.model_version_id and d.state = 'drift') as n_drift_events
from ml.v_sim_error_stream s
group by s.sim_run_id, s.run_name, s.model_version_id, s.model_name, s.version_label, s.algorithm;

insert into ml.simulation_run (run_name, description, target_series_code, warmup_start, sim_start, sim_end,
                               feature_list, detector_config, reaction_policy, random_seed, notes)
select 'sim2020_v1',
       'Monthly window slicing, simulated now = 2020-01-01, 83 steps to cutoff 2026-11-01. Control run.',
       ps.series_code, date '2011-01-01', date '2020-01-01', date '2026-11-01',
       array['month', 'is_hommali_harvest', 'paddy_last_known_thb_t', 'dit_hm100_g1_thb_t',
             'moc_export_qty_t', 'moc_export_avg_price_thb_t', 'wb_th5_usd_t', 'wb_vn5_usd_t',
             'ers_in5_usd_t', 'ers_in5_age_m', 'wb_urea_usd_t', 'wb_crude_usd_bbl', 'thb_usd',
             'cpi_headline_known', 'diesel_main_ptt_thb_l', 'enso_roni', 'rain_ne20_mm', 'rain_tkr5_mm',
             'wet_rice_production_t', 'wet_rice_yield_kg_rai', 'in_white_ban', 'in_broken_ban',
             'in_any_export_restriction', 'th_pledging', 'th_income_guarantee', 'th_delay_loan'],
       jsonb_build_object(
           'error_detectors', jsonb_build_array(
               jsonb_build_object('detector', 'page_hinkley', 'signal', 'abs_pct_error', 'params', jsonb_build_object('tune_on', 'warmup')),
               jsonb_build_object('detector', 'adwin',        'signal', 'abs_pct_error', 'params', jsonb_build_object('tune_on', 'warmup'))),
           'feature_detectors', jsonb_build_array(
               jsonb_build_object('detector', 'adwin', 'signal', 'feature',
                                  'features', jsonb_build_array('thb_usd', 'wb_th5_usd_t', 'enso_roni')))),
       'none', 42,
       'Excluded (missing during warm-up): dit_paddy_hm_thb_t (from 2020-11), vfa_vnjas_usd_t (2022), ers_vnjas_usd_t (2019-03..2025-02). '
       'ers_thhm_usd_t replaced by wb_th5_usd_t (ERS stops at 2026-02). Known real events for delay/false-alarm: '
       '2020-10..2021 price fall, 2023-07 India white-rice export ban, 2024-10 ban lifted, 2026-04 CPI jump.'
from ref.price_series ps
where ps.is_target
on conflict (run_name) do nothing;

grant select on feat.mv_feature_monthly to pipeline_writer, analyst_reader;
grant all    on feat.mv_feature_monthly to service_role;

grant select, insert, update, delete on ml.simulation_run, ml.model_checkpoint, ml.drift_event to pipeline_writer;
grant usage, select on all sequences in schema ml to pipeline_writer;
grant select on ml.simulation_run, ml.model_checkpoint, ml.drift_event,
                ml.v_forecast_evaluation, ml.v_sim_error_stream, ml.v_sim_run_summary to analyst_reader, authenticated;
grant select on ml.v_sim_error_stream, ml.v_sim_run_summary to pipeline_writer;
grant all on ml.simulation_run, ml.model_checkpoint, ml.drift_event to service_role;
grant all on all sequences in schema ml to service_role;

revoke all on function feat.asof_month(text, date), feat.features_as_of(date), ml.sim_steps(bigint)
    from public, anon, authenticated;
grant execute on function feat.asof_month(text, date), feat.features_as_of(date), ml.sim_steps(bigint)
    to pipeline_writer, analyst_reader, service_role;

do $$
declare
    t record;
begin
    for t in
        select n.nspname as sch, c.relname as tbl
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
        where c.relkind = 'r' and n.nspname = 'ml'
          and c.relname in ('simulation_run', 'model_checkpoint', 'drift_event')
    loop
        execute format('alter table %I.%I enable row level security', t.sch, t.tbl);
        execute format('drop policy if exists team_read on %I.%I', t.sch, t.tbl);
        execute format('create policy team_read on %I.%I for select to authenticated
                        using ((select ref.is_team_member()))', t.sch, t.tbl);
        execute format('drop policy if exists analyst_read on %I.%I', t.sch, t.tbl);
        execute format('create policy analyst_read on %I.%I for select to analyst_reader using (true)', t.sch, t.tbl);
        execute format('drop policy if exists pipeline_rw on %I.%I', t.sch, t.tbl);
        execute format('create policy pipeline_rw on %I.%I for all to pipeline_writer using (true) with check (true)',
                       t.sch, t.tbl);
    end loop;
end;
$$;

commit;

begin;

alter table ml.model_version drop constraint if exists model_version_algorithm_check;
alter table ml.model_version add constraint model_version_algorithm_check check (algorithm in (
    'naive_persistence', 'seasonal_naive',
    'linear_regression', 'random_forest', 'sarimax', 'transformer',
    'sarima', 'gradient_boosting',
    'river_arf', 'river_linear', 'river_pa', 'river_hoeffding_tree', 'river_knn', 'river_snarimax', 'sgd_regressor',
    'other'));

alter table ml.model_version drop constraint if exists model_version_training_window_check;
alter table ml.model_version add constraint model_version_training_window_check check (training_window in (
    'expanding', 'rolling_36m', 'rolling_60m', 'rolling_12m', 'recent_3m', 'seasonal', 'online', 'adwin', 'other'));

alter table ml.model_version add column if not exists update_strategy text not null default 'static';
alter table ml.model_version drop constraint if exists model_version_update_strategy_check;
alter table ml.model_version add constraint model_version_update_strategy_check check (update_strategy in (
    'static',
    'incremental',
    'state_update',
    'refit_scheduled',
    'refit_on_drift'));

alter table ml.model_version add column if not exists framework text;
alter table ml.model_version drop constraint if exists model_version_framework_check;
alter table ml.model_version add constraint model_version_framework_check
    check (framework is null or framework in ('river', 'sklearn', 'statsmodels', 'pytorch', 'other'));

alter table ml.model_version add column if not exists model_role text not null default 'candidate';
alter table ml.model_version drop constraint if exists model_version_model_role_check;
alter table ml.model_version add constraint model_version_model_role_check
    check (model_role in ('reference', 'candidate'));
alter table ml.model_version drop constraint if exists model_version_champion_is_candidate;
alter table ml.model_version add constraint model_version_champion_is_candidate
    check (status <> 'champion' or model_role = 'candidate');

drop index if exists ml.ux_model_one_champion;
create unique index if not exists ux_model_one_champion_per_run
    on ml.model_version (sim_run_id, target_series_code, horizon_months) nulls not distinct
    where status = 'champion';

create table if not exists ml.feature_set (
    feature_set_id           bigint generated always as identity primary key,
    name                     text not null unique,
    features                 text[] not null check (cardinality(features) > 0),
    selection_method         text not null,
    data_start               date not null,
    data_end                 date not null,
    evidence                 jsonb not null default '{}'::jsonb,
    evidence_path            text,
    code_version             text,
    created_by               text not null default current_user,
    created_at               timestamptz not null default now(),
    notes                    text,
    check (data_start <= data_end)
);
alter table ml.model_version add column if not exists feature_set_id bigint references ml.feature_set (feature_set_id);

alter table ml.simulation_run add column if not exists run_type text not null default 'online_sim';
alter table ml.simulation_run drop constraint if exists simulation_run_run_type_check;
alter table ml.simulation_run add constraint simulation_run_run_type_check
    check (run_type in ('backtest', 'online_sim'));
alter table ml.simulation_run add column if not exists feeds_run_id bigint references ml.simulation_run (sim_run_id);
alter table ml.simulation_run add column if not exists feature_set_id bigint references ml.feature_set (feature_set_id);
alter table ml.simulation_run add column if not exists promotion_rule jsonb not null default '{}'::jsonb;
alter table ml.simulation_run add column if not exists challenger_pool jsonb not null default '[]'::jsonb;

alter table ml.simulation_run drop constraint if exists simulation_run_reaction_policy_check;
alter table ml.simulation_run add constraint simulation_run_reaction_policy_check check (reaction_policy in (
    'none', 'alert_only', 'shadow_on_warning', 'shrink_window', 'reset', 'ensemble_reweight', 'champion_challenger'));

create or replace function ml.check_simulation_run()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_feeds_start date;
    v_fs_end      date;
begin
    if new.run_type = 'backtest' and new.feeds_run_id is not null then
        select sim_start into v_feeds_start from ml.simulation_run where sim_run_id = new.feeds_run_id;

        if new.sim_end > (v_feeds_start - interval '1 month')::date then
            raise exception 'backtest % ends % but feeds run starting %: last allowed cutoff is %',
                new.run_name, new.sim_end, v_feeds_start, (v_feeds_start - interval '1 month')::date;
        end if;
    end if;
    if new.run_type = 'online_sim' and new.feature_set_id is not null then
        select data_end into v_fs_end from ml.feature_set where feature_set_id = new.feature_set_id;
        if v_fs_end >= new.sim_start then
            raise exception 'feature set used data up to %, online run % starts %: selection would see the stream',
                v_fs_end, new.run_name, new.sim_start;
        end if;
    end if;
    return new;
end;
$$;
drop trigger if exists trg_check_simulation_run on ml.simulation_run;
create trigger trg_check_simulation_run
    before insert or update on ml.simulation_run
    for each row execute function ml.check_simulation_run();

alter table ml.promotion_decision add column if not exists sim_run_id bigint references ml.simulation_run (sim_run_id);
alter table ml.promotion_decision add column if not exists step_cutoff_date date;
alter table ml.promotion_decision add column if not exists trigger_type text not null default 'manual';
alter table ml.promotion_decision add column if not exists drift_event_id bigint references ml.drift_event (drift_event_id);
alter table ml.promotion_decision add column if not exists champion_mape numeric;
alter table ml.promotion_decision add column if not exists challenger_mape numeric;
alter table ml.promotion_decision add column if not exists reference_rmse numeric;
alter table ml.promotion_decision add column if not exists rule_snapshot jsonb not null default '{}'::jsonb;

alter table ml.promotion_decision drop constraint if exists promotion_decision_trigger_type_check;
alter table ml.promotion_decision add constraint promotion_decision_trigger_type_check
    check (trigger_type in ('initial', 'scheduled', 'drift', 'performance', 'rollback_check', 'manual'));
alter table ml.promotion_decision drop constraint if exists promotion_decision_decision_check;
alter table ml.promotion_decision add constraint promotion_decision_decision_check
    check (decision in ('INITIAL', 'KEEP', 'PROMOTE', 'ROLLBACK'));
alter table ml.promotion_decision drop constraint if exists promotion_decision_sim_time_check;
alter table ml.promotion_decision add constraint promotion_decision_sim_time_check
    check (sim_run_id is null or step_cutoff_date is not null);
create unique index if not exists ux_promotion_once
    on ml.promotion_decision (sim_run_id, step_cutoff_date, champion_version_id, challenger_version_id) nulls not distinct;

create table if not exists ml.champion_period (
    champion_period_id       bigint generated always as identity primary key,
    sim_run_id               bigint references ml.simulation_run (sim_run_id),
    target_series_code       text not null references ref.price_series (series_code),
    horizon_months           smallint not null check (horizon_months between 1 and 24),
    model_version_id         bigint not null references ml.model_version (model_version_id),
    valid_from               date not null,
    valid_to                 date,
    decision_id              bigint references ml.promotion_decision (decision_id),
    created_at               timestamptz not null default now(),
    check (valid_to is null or valid_to > valid_from)
);
create unique index if not exists ux_champion_open
    on ml.champion_period (sim_run_id, target_series_code, horizon_months) nulls not distinct
    where valid_to is null;
create unique index if not exists ux_champion_start
    on ml.champion_period (sim_run_id, target_series_code, horizon_months, valid_from) nulls not distinct;

create or replace view ml.v_system_forecast
with (security_invoker = true) as
select c.sim_run_id, r.run_name, f.feature_cutoff_date, f.target_month, f.horizon_months,
       c.model_version_id, m.algorithm, m.training_window, m.update_strategy,
       f.y_pred, e.y_actual, e.error, e.abs_error, e.ape_pct, e.label_available_at
from ml.champion_period c
join ml.forecast f
  on f.model_version_id = c.model_version_id
 and f.sim_run_id is not distinct from c.sim_run_id
 and f.horizon_months = c.horizon_months
 and f.feature_cutoff_date >= c.valid_from
 and (c.valid_to is null or f.feature_cutoff_date < c.valid_to)
join ml.model_version m on m.model_version_id = c.model_version_id
left join ml.simulation_run r on r.sim_run_id = c.sim_run_id
left join ml.v_forecast_evaluation e on e.forecast_id = f.forecast_id;

create or replace view feat.v_series_long
with (security_invoker = true) as
select 'PRICE:' || series_code as series_key, 'obs.price_monthly' as source_table,
       period_month, price::numeric as value, available_at
from obs.price_monthly
union all
select 'FX:' || currency_id, 'obs.fx_rate_monthly', period_month, mid_transfer_selling, available_at
from obs.fx_rate_monthly where mid_transfer_selling is not null
union all
select 'CPI:' || region_code || ':' || commodity_code, 'obs.cpi_monthly', period_month, cpi_index, available_at
from obs.cpi_monthly
union all
select 'DIESEL:' || brand_scope || ':' || grade, 'obs.diesel_retail_price_monthly', period_month, price_avg_thb_l, available_at
from obs.diesel_retail_price_monthly where price_avg_thb_l is not null
union all
select 'ENSO:' || index_name, 'obs.enso_monthly', period_month, index_value, available_at
from obs.enso_monthly
union all
select 'RAIN_GRP:' || group_code, 'feat.v_rain_group_monthly', period_month, rain_avg_mm, available_at
from feat.v_rain_group_monthly
union all
select 'RAIN_PROV:' || province_code, 'obs.rainfall_province_monthly', period_month, rain_avg_mm, available_at
from obs.rainfall_province_monthly
union all
select 'MOC:EXPORT_QTY_T', 'feat.v_hommali_export_monthly', period_month, export_quantity_t, available_at
from feat.v_hommali_export_monthly where export_quantity_t is not null
union all
select 'MOC:EXPORT_PRICE_THB_T', 'feat.v_hommali_export_monthly', period_month, average_export_price_thb_per_ton, available_at
from feat.v_hommali_export_monthly where average_export_price_thb_per_ton is not null;

create or replace function feat.asof_value(p_series_key text, p_cutoff date)
returns table (period_month date, value numeric, available_at date)
language sql
stable
set search_path = ''
as $$
    select s.period_month, s.value, s.available_at
    from feat.v_series_long s
    where s.series_key = p_series_key and s.available_at <= p_cutoff
    order by s.period_month desc
    limit 1;
$$;

create or replace function feat.asof_history(p_series_key text, p_cutoff date, p_months integer default null)
returns table (period_month date, value numeric, available_at date)
language sql
stable
set search_path = ''
as $$
    select h.period_month, h.value, h.available_at
    from (select s.period_month, s.value, s.available_at
          from feat.v_series_long s
          where s.series_key = p_series_key and s.available_at <= p_cutoff
          order by s.period_month desc
          limit p_months) h
    order by h.period_month;
$$;

create or replace function ops.run_quality_checks(p_run_id bigint default null)
returns setof ops.data_quality_result
language plpgsql
set search_path = ''
as $$
declare
    v_target text := (select series_code from ref.price_series where is_target);
    v_now    timestamptz := now();
begin

    insert into ops.data_quality_result (run_id, table_name, check_name, status, observed_value, threshold, details, checked_at)
    select p_run_id, 'obs.price_monthly', 'target_no_gaps',
           case when gaps = 0 then 'pass' else 'fail' end, gaps, 0,
           jsonb_build_object('series', v_target, 'first', first_m, 'last', last_m), v_now
    from (select min(period_month) first_m, max(period_month) last_m,
                 (extract(year from age(max(period_month), min(period_month))) * 12
                  + extract(month from age(max(period_month), min(period_month))) + 1 - count(*))::int gaps
          from obs.price_monthly where series_code = v_target) t;

    insert into ops.data_quality_result (run_id, table_name, check_name, status, observed_value, threshold, details, checked_at)
    select p_run_id, 'obs.price_monthly', 'price_positive',
           case when n = 0 then 'pass' else 'fail' end, n, 0, '{}'::jsonb, v_now
    from (select count(*) n from obs.price_monthly where price <= 0) t;

    insert into ops.data_quality_result (run_id, table_name, check_name, status, observed_value, threshold, details, checked_at)
    select p_run_id, 'obs.rainfall_province_monthly', 'rain_range_0_2000mm',
           case when n = 0 then 'pass' else 'fail' end, n, 0, '{}'::jsonb, v_now
    from (select count(*) n from obs.rainfall_province_monthly where rain_avg_mm < 0 or rain_avg_mm > 2000) t;
    insert into ops.data_quality_result (run_id, table_name, check_name, status, observed_value, threshold, details, checked_at)
    select p_run_id, 'obs.fx_rate_monthly', 'usd_thb_range_20_50',
           case when n = 0 then 'pass' else 'fail' end, n, 0, '{}'::jsonb, v_now
    from (select count(*) n from obs.fx_rate_monthly
          where currency_id = 'USD' and (mid_transfer_selling < 20 or mid_transfer_selling > 50)) t;

    insert into ops.data_quality_result (run_id, table_name, check_name, status, observed_value, threshold, details, checked_at)
    select p_run_id, 'obs.export_trade_monthly', 'import_not_negative',
           case when n = 0 then 'pass' else 'fail' end, n, 0, '{}'::jsonb, v_now
    from (select count(*) n from obs.export_trade_monthly where import_value_thb < 0 or import_quantity_t < 0) t;

    insert into ops.data_quality_result (run_id, table_name, check_name, status, observed_value, threshold, details, checked_at)
    select p_run_id, 'feat.mv_feature_monthly', 'label_after_cutoff',
           case when n = 0 then 'pass' else 'fail' end, n, 0, '{}'::jsonb, v_now
    from (select count(*) n from feat.mv_feature_monthly
          where label_paddy_thb_t is not null
            and (label_available_at is null or label_available_at <= feature_cutoff_date)) t;

    insert into ops.data_quality_result (run_id, table_name, check_name, status, observed_value, threshold, details, checked_at)
    select p_run_id, 'feat.mv_feature_monthly', 'no_leakage',
           case when n = 0 then 'pass' else 'fail' end, n, 0, '{}'::jsonb, v_now
    from (select count(*) n from feat.mv_feature_monthly
          where paddy_last_known_month >= feature_cutoff_date or moc_export_known_month >= feature_cutoff_date
             or cpi_known_month >= feature_cutoff_date or enso_known_month >= feature_cutoff_date
             or rain_known_month >= feature_cutoff_date or ers_thhm_known_month >= feature_cutoff_date
             or wb_th5_known_month >= feature_cutoff_date or ers_in5_known_month >= feature_cutoff_date) t;

    insert into ops.data_quality_result (run_id, table_name, check_name, status, observed_value, threshold, details, checked_at)
    select p_run_id, 'obs.price_monthly', 'freshness:' || series_code,
           case when age_m <= 3 then 'pass' when age_m <= 12 then 'warn' else 'fail' end, age_m, 3,
           jsonb_build_object('last_month', last_m, 'reference_cutoff', ref_cutoff), v_now
    from (select p.series_code, max(p.period_month) last_m, x.ref_cutoff,
                 ((extract(year from x.ref_cutoff) - extract(year from max(p.period_month))) * 12
                  + extract(month from x.ref_cutoff) - extract(month from max(p.period_month)))::int age_m
          from obs.price_monthly p
          cross join (select max(feature_cutoff_date) - 31 as ref_cutoff from feat.mv_feature_monthly) x
          where p.series_code in ('OAE_API_HM_PADDY_FARMGATE', 'WB_TH5', 'WB_VN5', 'ERS_THHM', 'ERS_IN5',
                                  'DIT_R11029_HM100_G1', 'WB_UREA', 'WB_CRUDE_AVG')
          group by p.series_code, x.ref_cutoff) t;

    return query select * from ops.data_quality_result where checked_at = v_now order by result_id;
end;
$$;

insert into ml.feature_set (name, features, selection_method, data_start, data_end, notes)
select 'fs_availability_v1', r.feature_list, 'availability_only', date '2011-01-01', date '2019-11-01',
       'Placeholder: features with data for the whole warm-up. Replace with the result of feature selection (phase 2.5).'
from ml.simulation_run r where r.run_name = 'sim2020_v1'
on conflict (name) do nothing;

update ml.simulation_run r
set run_type = 'online_sim',
    feature_set_id = (select feature_set_id from ml.feature_set where name = 'fs_availability_v1')
where r.run_name = 'sim2020_v1' and r.feature_set_id is null;

with pool as (
    select jsonb_build_array(
        jsonb_build_object('algorithm', 'linear_regression', 'framework', 'river',       'update_strategy', 'incremental',
                           'windows', jsonb_build_array('online'),
                           'note', 'learn_one every month; scaler also online'),
        jsonb_build_object('algorithm', 'random_forest',     'framework', 'river',       'update_strategy', 'incremental',
                           'windows', jsonb_build_array('online'),
                           'note', 'adaptive random forest (ARF) for the online run; sklearn refit for the backtest'),
        jsonb_build_object('algorithm', 'sarimax',           'framework', 'statsmodels', 'update_strategy', 'state_update',
                           'windows', jsonb_build_array('expanding', 'rolling_60m'),
                           'note', 'append each month without re-estimating; full refit when promoted or on drift'),
        jsonb_build_object('algorithm', 'transformer',       'framework', 'pytorch',     'update_strategy', 'refit_on_drift',
                           'windows', jsonb_build_array('expanding', 'rolling_60m'),
                           'note', 'too costly to retrain every month; fine-tune on drift and every 12 steps'),
        jsonb_build_object('algorithm', 'naive_persistence', 'framework', 'other',       'update_strategy', 'static',
                           'role', 'reference', 'note', 'guardrail: every candidate must beat it'),
        jsonb_build_object('algorithm', 'seasonal_naive',    'framework', 'other',       'update_strategy', 'static',
                           'role', 'reference', 'note', 'guardrail')) as j
),
rule as (
    select jsonb_build_object(
        'status', 'proposal - confirm before running',
        'initial_champion', 'lowest RMSE in the backtest among candidates that beat naive_persistence',
        'evaluate_every_steps', 12,
        'also_evaluate_on', jsonb_build_array('drift'),
        'eval_window_months', 12,
        'min_eval_months', 6,
        'primary_metric', 'rmse',
        'min_improvement_pct', 5,
        'guardrail', jsonb_build_object('mae_max_worse_pct', 2, 'must_beat_reference', 'naive_persistence'),
        'challengers_run_in_shadow', true,
        'rollback', jsonb_build_object('check_after_months', 6, 'max_worse_pct_vs_previous', 5)) as j
)
insert into ml.simulation_run (run_name, run_type, description, target_series_code, warmup_start, sim_start, sim_end,
                               feature_list, feature_set_id, detector_config, reaction_policy, promotion_rule,
                               challenger_pool, random_seed, notes)
select v.run_name, v.run_type, v.description, r.target_series_code, v.warmup_start, v.sim_start, v.sim_end,
       r.feature_list, r.feature_set_id, r.detector_config, v.reaction_policy, rule.j, pool.j, 42, v.notes
from (values
        ('baseline_wf_2015_2019', 'backtest',
         'Walk-forward backtest inside the warm-up: picks the initial champion of sim2020_cc_v1. Uses no data published after 2020-01-01.',
         date '2011-01-01', date '2015-01-01', date '2019-12-01', 'none',
         'Each step refits/updates every model on labels known at that cutoff, predicts the next origin.'),
        ('sim2020_cc_v1', 'online_sim',
         'Champion / challenger on the online stream: champion serves, challengers run in shadow, promotion by rule.',
         date '2011-01-01', date '2020-01-01', date '2026-11-01', 'champion_challenger',
         'Compare with sim2020_v1 (control, no reaction).')
     ) as v(run_name, run_type, description, warmup_start, sim_start, sim_end, reaction_policy, notes)
cross join pool cross join rule
cross join (select * from ml.simulation_run where run_name = 'sim2020_v1') r
on conflict (run_name) do nothing;

update ml.simulation_run b
set feeds_run_id = (select sim_run_id from ml.simulation_run where run_name = 'sim2020_cc_v1')
where b.run_name = 'baseline_wf_2015_2019' and b.feeds_run_id is null;

grant select, insert, update, delete on ml.feature_set, ml.champion_period to pipeline_writer;
grant usage, select on all sequences in schema ml to pipeline_writer;
grant select on ml.feature_set, ml.champion_period, ml.v_system_forecast to analyst_reader, authenticated, pipeline_writer;
grant select on feat.v_series_long to analyst_reader, pipeline_writer;
grant all on ml.feature_set, ml.champion_period to service_role;
grant all on all sequences in schema ml to service_role;
grant select on feat.v_series_long to service_role;

revoke all on function feat.asof_value(text, date), feat.asof_history(text, date, integer),
                       ops.run_quality_checks(bigint), ml.check_simulation_run() from public, anon, authenticated;
grant execute on function feat.asof_value(text, date), feat.asof_history(text, date, integer)
    to pipeline_writer, analyst_reader, service_role;
grant execute on function ops.run_quality_checks(bigint) to pipeline_writer, service_role;
grant insert on ops.data_quality_result to pipeline_writer;

do $$
declare
    t record;
begin
    for t in
        select n.nspname as sch, c.relname as tbl
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
        where c.relkind = 'r' and n.nspname = 'ml' and c.relname in ('feature_set', 'champion_period')
    loop
        execute format('alter table %I.%I enable row level security', t.sch, t.tbl);
        execute format('drop policy if exists team_read on %I.%I', t.sch, t.tbl);
        execute format('create policy team_read on %I.%I for select to authenticated
                        using ((select ref.is_team_member()))', t.sch, t.tbl);
        execute format('drop policy if exists analyst_read on %I.%I', t.sch, t.tbl);
        execute format('create policy analyst_read on %I.%I for select to analyst_reader using (true)', t.sch, t.tbl);
        execute format('drop policy if exists pipeline_rw on %I.%I', t.sch, t.tbl);
        execute format('create policy pipeline_rw on %I.%I for all to pipeline_writer using (true) with check (true)',
                       t.sch, t.tbl);
    end loop;
end;
$$;

commit;
