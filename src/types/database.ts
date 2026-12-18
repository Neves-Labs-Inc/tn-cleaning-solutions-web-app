// Hand-maintained. Every schema change lands here in the same task that writes the migration.
//
// The `Relationships` and `Functions` members are not decoration: supabase-js resolves
// `SupabaseClient<Database>` through `Database['public'] extends GenericSchema ? ... : never`, and
// GenericSchema requires a `Relationships` array on every table and view plus a `Functions` map.
// Without them the whole type silently degrades to `never`, `.from(...).select(...)` returns
// `never` rows, and nothing here checks anything. Added 2026-09-18 after exactly that: the type had
// been inert since the supabase-js 2.104 typings landed.
//
// Relationships lists the real foreign keys of the public schema, because that is what PostgREST
// embeds resolve against. Two known omissions, both deliberate: `employees.user_id` points at
// `auth.users`, which is not in this type and cannot be embedded from `public`; and the views carry
// an empty list because no caller embeds through a view on a typed client. The four
// `*_employee_view` views (plus `clients_employee_view`, 20261216120000: a Cleaner's only door to
// client names, id and name only) are security_invoker views over SECURITY DEFINER functions in the
// unexposed `private` schema (20261004120000), so they have no foreign keys for PostgREST to infer:
// their embeds go through computed relationships, SQL functions in `public` named after the embed
// target (`appointments_employee_view`, `employees_employee_view`, `clients`, `client_locations`,
// `jobs_employee_view`). `client_last_visits` (20261221120000) is a security_invoker view over
// `client_last_visits_on(date)`, admin-only through RLS: per client, last and next visit and days
// quiet (a SQL integer; null when not quiet). Functions lists the invoice write functions (20261009140000 onward), the
// RPCs the invoice ledger calls through the typed session client; `p_lines` is the Billed amounts
// TypeScript priced. It also lists the two Clock correction functions (20261010120000), which refuse
// through `clock_error` the same way, with the overlap's clashing assignment id in `hint`, and the
// Payroll write functions (20261014231000, 20261014233000, 20261123100000), which refuse through `payroll_error`;
// `finalize_pay_runs` and `mark_pay_runs_paid` instead return one row per target with `code` 'ok'
// or the refusal code. The
// other SQL functions are called through untyped clients and stay out until a
// typed caller needs them. Every invoice function refuses through `invoice_error`: the PostgREST
// error's `details` is the code.
//
// `clock_corrections` and `odd_duration_acknowledgements` are append-only audit tables: admins can
// select them, and only the SECURITY DEFINER functions above ever insert.
//
// `invoices_with_status` is a security_invoker projection of `invoices`, one row per invoice.
// Its Row follows the database's real column nullability, not the narrowed `invoices` Row: `notes`,
// `created_at` and `updated_at` have no NOT NULL constraint on the table, so they are nullable here.
// `total_cents` is derived: the sum of the invoice's live, uncancelled lines (0 when none).
// `effective_status` is `status` with an issued, past-due invoice reported as 'overdue'.
// `activity_date` is `issued_date`, else the Eastern date of `created_at`; the ledger orders by it.
//
// `npm run db:check-types` (run in CI) fails when a table, view or column name here and in the
// database `public` schema disagree. It compares names only, never types or nullability.
export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[]

export type Database = {
  public: {
    Tables: {
      employees: {
        Row: {
          id: string
          user_id: string
          full_name: string
          phone: string
          started_at: string | null
          address: string | null
          e_transfer_contact: string | null
          default_payout_method: string | null
          is_active: boolean
          created_at: string
          updated_at: string
          is_archived: boolean
        }
        Insert: {
          id?: string
          user_id: string
          full_name: string
          phone: string
          started_at?: string | null
          address?: string | null
          e_transfer_contact?: string | null
          default_payout_method?: string | null
          is_active: boolean
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Update: {
          id?: string
          user_id?: string
          full_name?: string
          phone?: string
          started_at?: string | null
          address?: string | null
          e_transfer_contact?: string | null
          default_payout_method?: string | null
          is_active?: boolean
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Relationships: []
      }
      clients: {
        Row: {
          id: string
          name: string
          email: string
          phone: string
          address: string
          notes: string
          is_active: boolean
          created_at: string
          updated_at: string
          is_archived: boolean
          start_date: string | null
        }
        Insert: {
          id?: string
          name: string
          email: string
          phone: string
          address: string
          notes: string
          is_active: boolean
          created_at?: string
          updated_at?: string
          is_archived?: boolean
          start_date?: string | null
        }
        Update: {
          id?: string
          name?: string
          email?: string
          phone?: string
          address?: string
          notes?: string
          is_active?: boolean
          created_at?: string
          updated_at?: string
          is_archived?: boolean
          start_date?: string | null
        }
        Relationships: []
      }
      client_locations: {
        Row: {
          id: string
          client_id: string
          label: string
          address: string
          notes: string | null
          is_active: boolean
          created_at: string
          updated_at: string
          is_archived: boolean
        }
        Insert: {
          id?: string
          client_id: string
          label?: string
          address: string
          notes?: string | null
          is_active?: boolean
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Update: {
          id?: string
          client_id?: string
          label?: string
          address?: string
          notes?: string | null
          is_active?: boolean
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Relationships: [
          {
            foreignKeyName: 'client_locations_client_id_fkey'
            columns: ['client_id']
            isOneToOne: false
            referencedRelation: 'clients'
            referencedColumns: ['id']
          },
        ]
      }
      jobs: {
        Row: {
          id: string
          name: string
          description: string | null
          hourly_rate_cents: number
          pay_premium_cents: number
          estimated_duration_minutes: number | null
          created_at: string
          updated_at: string
          is_archived: boolean
        }
        Insert: {
          id?: string
          name: string
          description?: string | null
          hourly_rate_cents: number
          pay_premium_cents?: number
          estimated_duration_minutes?: number | null
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Update: {
          id?: string
          name?: string
          description?: string | null
          hourly_rate_cents?: number
          pay_premium_cents?: number
          estimated_duration_minutes?: number | null
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Relationships: []
      }
      client_job_pricing: {
        Row: {
          id: string
          client_id: string
          job_id: string
          hourly_rate_cents: number
          effective_from: string
          notes: string | null
          created_at: string | null
          updated_at: string | null
          is_archived: boolean
        }
        Insert: {
          id?: string
          client_id: string
          job_id: string
          hourly_rate_cents: number
          effective_from: string
          notes?: string | null
          created_at?: string | null
          updated_at?: string | null
          is_archived?: boolean
        }
        Update: {
          id?: string
          client_id?: string
          job_id?: string
          hourly_rate_cents?: number
          effective_from?: string
          notes?: string | null
          created_at?: string | null
          updated_at?: string | null
          is_archived?: boolean
        }
        Relationships: [
          {
            foreignKeyName: 'client_job_pricing_client_id_fkey'
            columns: ['client_id']
            isOneToOne: false
            referencedRelation: 'clients'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'client_job_pricing_job_id_fkey'
            columns: ['job_id']
            isOneToOne: false
            referencedRelation: 'jobs'
            referencedColumns: ['id']
          },
        ]
      }
      recurrence_series: {
        Row: {
          id: string
          interval_unit: 'day' | 'week' | 'month'
          interval_count: number
          start_date: string
          end_date: string | null
          max_occurrences: number | null
          client_id: string
          job_id: string
          location_id: string | null
          is_active: boolean
          created_at: string
          updated_at: string
          is_archived: boolean
          anchor_date: string | null
          generated_through: string | null
          default_start_time: string | null
          default_end_time: string | null
          default_notes: string | null
        }
        Insert: {
          id?: string
          interval_unit: 'day' | 'week' | 'month'
          interval_count?: number
          start_date: string
          end_date?: string | null
          max_occurrences?: number | null
          client_id: string
          job_id: string
          location_id?: string | null
          is_active: boolean
          created_at?: string
          updated_at?: string
          is_archived?: boolean
          anchor_date?: string | null
          generated_through?: string | null
          default_start_time?: string | null
          default_end_time?: string | null
          default_notes?: string | null
        }
        Update: {
          id?: string
          interval_unit?: 'day' | 'week' | 'month'
          interval_count?: number
          start_date?: string
          end_date?: string | null
          max_occurrences?: number | null
          client_id?: string
          job_id?: string
          location_id?: string | null
          is_active?: boolean
          created_at?: string
          updated_at?: string
          is_archived?: boolean
          anchor_date?: string | null
          generated_through?: string | null
          default_start_time?: string | null
          default_end_time?: string | null
          default_notes?: string | null
        }
        Relationships: [
          {
            foreignKeyName: 'recurrence_series_client_id_fkey'
            columns: ['client_id']
            isOneToOne: false
            referencedRelation: 'clients'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'recurrence_series_job_id_fkey'
            columns: ['job_id']
            isOneToOne: false
            referencedRelation: 'jobs'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'recurrence_series_location_id_fkey'
            columns: ['location_id']
            isOneToOne: false
            referencedRelation: 'client_locations'
            referencedColumns: ['id']
          },
        ]
      }
      recurrence_series_employees: {
        Row: {
          series_id: string
          employee_id: string
          created_at: string | null
        }
        Insert: {
          series_id: string
          employee_id: string
          created_at?: string | null
        }
        Update: {
          series_id?: string
          employee_id?: string
          created_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: 'recurrence_series_employees_series_id_fkey'
            columns: ['series_id']
            isOneToOne: false
            referencedRelation: 'recurrence_series'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'recurrence_series_employees_employee_id_fkey'
            columns: ['employee_id']
            isOneToOne: false
            referencedRelation: 'employees'
            referencedColumns: ['id']
          },
        ]
      }
      appointments: {
        Row: {
          id: string
          client_id: string
          job_id: string
          recurrence_series_id: string | null
          location_id: string | null
          scheduled_date: string
          scheduled_start_time: string
          scheduled_end_time: string
          price_override_cents: number | null
          status: 'scheduled' | 'in_progress' | 'completed' | 'cancelled'
          manually_completed: boolean
          completed_at: string | null
          notes: string
          created_at: string
          updated_at: string
          is_archived: boolean
        }
        Insert: {
          id?: string
          client_id: string
          job_id: string
          recurrence_series_id?: string | null
          location_id?: string | null
          scheduled_date: string
          scheduled_start_time: string
          scheduled_end_time: string
          price_override_cents?: number | null
          status?: 'scheduled' | 'in_progress' | 'completed' | 'cancelled'
          manually_completed?: boolean
          completed_at?: string | null
          notes: string
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Update: {
          id?: string
          client_id?: string
          job_id?: string
          recurrence_series_id?: string | null
          location_id?: string | null
          scheduled_date?: string
          scheduled_start_time?: string
          scheduled_end_time?: string
          price_override_cents?: number | null
          status?: 'scheduled' | 'in_progress' | 'completed' | 'cancelled'
          manually_completed?: boolean
          completed_at?: string | null
          notes?: string
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Relationships: [
          {
            foreignKeyName: 'appointments_client_id_fkey'
            columns: ['client_id']
            isOneToOne: false
            referencedRelation: 'clients'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'appointments_job_id_fkey'
            columns: ['job_id']
            isOneToOne: false
            referencedRelation: 'jobs'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'appointments_location_id_fkey'
            columns: ['location_id']
            isOneToOne: false
            referencedRelation: 'client_locations'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'appointments_recurrence_series_id_fkey'
            columns: ['recurrence_series_id']
            isOneToOne: false
            referencedRelation: 'recurrence_series'
            referencedColumns: ['id']
          },
        ]
      }
      appointment_employees: {
        Row: {
          id: string
          appointment_id: string
          employee_id: string
          clocked_in_at: string | null
          clocked_out_at: string | null
          admin_notes: string
          created_at: string
          updated_at: string
          is_archived: boolean
        }
        Insert: {
          id?: string
          appointment_id: string
          employee_id: string
          clocked_in_at?: string | null
          clocked_out_at?: string | null
          admin_notes: string
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Update: {
          id?: string
          appointment_id?: string
          employee_id?: string
          clocked_in_at?: string | null
          clocked_out_at?: string | null
          admin_notes?: string
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Relationships: [
          {
            foreignKeyName: 'appointment_employees_appointment_id_fkey'
            columns: ['appointment_id']
            isOneToOne: false
            referencedRelation: 'appointments'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'appointment_employees_employee_id_fkey'
            columns: ['employee_id']
            isOneToOne: false
            referencedRelation: 'employees'
            referencedColumns: ['id']
          },
        ]
      }
      invoices: {
        Row: {
          id: string
          client_id: string
          status: 'draft' | 'issued' | 'paid' | 'void'
          issued_date: string | null
          due_date: string | null
          notes: string
          created_at: string
          updated_at: string
          is_archived: boolean
          invoice_number: string | null
          is_automatic: boolean
          paid_date: string | null
          payment_method: string | null
          payment_reference: string | null
          internal_note: string | null
          is_mark_paid: boolean
        }
        Insert: {
          id?: string
          client_id: string
          status?: 'draft' | 'issued' | 'paid' | 'void'
          issued_date?: string | null
          due_date?: string | null
          notes: string
          created_at?: string
          updated_at?: string
          is_archived?: boolean
          invoice_number?: string | null
          is_automatic?: boolean
          paid_date?: string | null
          payment_method?: string | null
          payment_reference?: string | null
          internal_note?: string | null
          is_mark_paid?: boolean
        }
        Update: {
          id?: string
          client_id?: string
          status?: 'draft' | 'issued' | 'paid' | 'void'
          issued_date?: string | null
          due_date?: string | null
          notes?: string
          created_at?: string
          updated_at?: string
          is_archived?: boolean
          invoice_number?: string | null
          is_automatic?: boolean
          paid_date?: string | null
          payment_method?: string | null
          payment_reference?: string | null
          internal_note?: string | null
          is_mark_paid?: boolean
        }
        Relationships: [
          {
            foreignKeyName: 'invoices_client_id_fkey'
            columns: ['client_id']
            isOneToOne: false
            referencedRelation: 'clients'
            referencedColumns: ['id']
          },
        ]
      }
      invoice_appointments: {
        Row: {
          invoice_id: string
          appointment_id: string
          billed_amount_cents: number | null
          billed_rate_cents: number | null
          billed_minutes: number | null
          cancelled_at: string | null
          created_at: string
          updated_at: string
          is_archived: boolean
        }
        Insert: {
          invoice_id: string
          appointment_id: string
          billed_amount_cents?: number | null
          billed_rate_cents?: number | null
          billed_minutes?: number | null
          cancelled_at?: string | null
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Update: {
          invoice_id?: string
          appointment_id?: string
          billed_amount_cents?: number | null
          billed_rate_cents?: number | null
          billed_minutes?: number | null
          cancelled_at?: string | null
          created_at?: string
          updated_at?: string
          is_archived?: boolean
        }
        Relationships: [
          {
            foreignKeyName: 'invoice_appointments_appointment_id_fkey'
            columns: ['appointment_id']
            isOneToOne: false
            referencedRelation: 'appointments'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'invoice_appointments_invoice_id_fkey'
            columns: ['invoice_id']
            isOneToOne: false
            referencedRelation: 'invoices'
            referencedColumns: ['id']
          },
        ]
      }
      payment_methods: {
        Row: {
          id: string
          name: string
          is_hidden: boolean
          sort_order: number
          created_at: string
        }
        Insert: {
          id?: string
          name: string
          is_hidden?: boolean
          sort_order: number
          created_at?: string
        }
        Update: {
          id?: string
          name?: string
          is_hidden?: boolean
          sort_order?: number
          created_at?: string
        }
        Relationships: []
      }
      invoice_number_counters: {
        Row: {
          year: number
          last_value: number
        }
        Insert: {
          year: number
          last_value?: number
        }
        Update: {
          year?: number
          last_value?: number
        }
        Relationships: []
      }
      clock_corrections: {
        Row: {
          id: string
          appointment_employee_id: string
          corrected_by: string
          corrected_by_name: string
          corrected_at: string
          old_clock_in: string | null
          old_clock_out: string | null
          new_clock_in: string | null
          new_clock_out: string | null
          reason: string | null
        }
        Insert: {
          id?: string
          appointment_employee_id: string
          corrected_by: string
          corrected_by_name: string
          corrected_at?: string
          old_clock_in?: string | null
          old_clock_out?: string | null
          new_clock_in?: string | null
          new_clock_out?: string | null
          reason?: string | null
        }
        Update: {
          id?: string
          appointment_employee_id?: string
          corrected_by?: string
          corrected_by_name?: string
          corrected_at?: string
          old_clock_in?: string | null
          old_clock_out?: string | null
          new_clock_in?: string | null
          new_clock_out?: string | null
          reason?: string | null
        }
        Relationships: [
          {
            foreignKeyName: 'clock_corrections_appointment_employee_id_fkey'
            columns: ['appointment_employee_id']
            isOneToOne: false
            referencedRelation: 'appointment_employees'
            referencedColumns: ['id']
          },
        ]
      }
      odd_duration_acknowledgements: {
        Row: {
          id: string
          appointment_employee_id: string
          acknowledged_by: string
          acknowledged_by_name: string
          acknowledged_at: string
          clock_in: string
          clock_out: string
          note: string
        }
        Insert: {
          id?: string
          appointment_employee_id: string
          acknowledged_by: string
          acknowledged_by_name: string
          acknowledged_at?: string
          clock_in: string
          clock_out: string
          note: string
        }
        Update: {
          id?: string
          appointment_employee_id?: string
          acknowledged_by?: string
          acknowledged_by_name?: string
          acknowledged_at?: string
          clock_in?: string
          clock_out?: string
          note?: string
        }
        Relationships: [
          {
            foreignKeyName: 'odd_duration_acknowledgements_appointment_employee_id_fkey'
            columns: ['appointment_employee_id']
            isOneToOne: false
            referencedRelation: 'appointment_employees'
            referencedColumns: ['id']
          },
        ]
      }
      pay_rates: {
        Row: {
          id: string
          employee_id: string
          hourly_rate_cents: number
          effective_from: string
          is_archived: boolean
          created_at: string
        }
        Insert: {
          id?: string
          employee_id: string
          hourly_rate_cents: number
          effective_from: string
          is_archived?: boolean
          created_at?: string
        }
        Update: {
          id?: string
          employee_id?: string
          hourly_rate_cents?: number
          effective_from?: string
          is_archived?: boolean
          created_at?: string
        }
        Relationships: [
          {
            foreignKeyName: 'pay_rates_employee_id_fkey'
            columns: ['employee_id']
            isOneToOne: false
            referencedRelation: 'employees'
            referencedColumns: ['id']
          },
        ]
      }
      // Written only by the Payroll SECURITY DEFINER functions; authenticated has SELECT only.
      pay_runs: {
        Row: {
          id: string
          employee_id: string
          period_start: string
          kind: 'regular' | 'off_cycle'
          status: 'draft' | 'finalized' | 'paid'
          finalized_at: string | null
          paid_on: string | null
          payout_method: string | null
          split_parts: Json | null
          paid_at: string | null
          created_at: string
          created_by: string
        }
        Insert: {
          id?: string
          employee_id: string
          period_start: string
          kind: 'regular' | 'off_cycle'
          status?: 'draft' | 'finalized' | 'paid'
          finalized_at?: string | null
          paid_on?: string | null
          payout_method?: string | null
          split_parts?: Json | null
          paid_at?: string | null
          created_at?: string
          created_by: string
        }
        Update: {
          id?: string
          employee_id?: string
          period_start?: string
          kind?: 'regular' | 'off_cycle'
          status?: 'draft' | 'finalized' | 'paid'
          finalized_at?: string | null
          paid_on?: string | null
          payout_method?: string | null
          split_parts?: Json | null
          paid_at?: string | null
          created_at?: string
          created_by?: string
        }
        Relationships: [
          {
            foreignKeyName: 'pay_runs_employee_id_fkey'
            columns: ['employee_id']
            isOneToOne: false
            referencedRelation: 'employees'
            referencedColumns: ['id']
          },
        ]
      }
      // The claim. The frozen columns are null until the run is paid, then all set.
      pay_run_lines: {
        Row: {
          id: string
          pay_run_id: string
          appointment_employee_id: string
          scheduled_date: string | null
          client_name: string | null
          job_name: string | null
          minutes: number | null
          rate_cents: number | null
          amount_cents: number | null
          created_at: string
        }
        Insert: {
          id?: string
          pay_run_id: string
          appointment_employee_id: string
          scheduled_date?: string | null
          client_name?: string | null
          job_name?: string | null
          minutes?: number | null
          rate_cents?: number | null
          amount_cents?: number | null
          created_at?: string
        }
        Update: {
          id?: string
          pay_run_id?: string
          appointment_employee_id?: string
          scheduled_date?: string | null
          client_name?: string | null
          job_name?: string | null
          minutes?: number | null
          rate_cents?: number | null
          amount_cents?: number | null
          created_at?: string
        }
        Relationships: [
          {
            foreignKeyName: 'pay_run_lines_pay_run_id_fkey'
            columns: ['pay_run_id']
            isOneToOne: false
            referencedRelation: 'pay_runs'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'pay_run_lines_appointment_employee_id_fkey'
            columns: ['appointment_employee_id']
            isOneToOne: true
            referencedRelation: 'appointment_employees'
            referencedColumns: ['id']
          },
        ]
      }
      pay_adjustments: {
        Row: {
          id: string
          pay_run_id: string
          amount_cents: number
          reason: string
          appointment_employee_id: string | null
          created_by: string
          created_at: string
        }
        Insert: {
          id?: string
          pay_run_id: string
          amount_cents: number
          reason: string
          appointment_employee_id?: string | null
          created_by: string
          created_at?: string
        }
        Update: {
          id?: string
          pay_run_id?: string
          amount_cents?: number
          reason?: string
          appointment_employee_id?: string | null
          created_by?: string
          created_at?: string
        }
        Relationships: [
          {
            foreignKeyName: 'pay_adjustments_pay_run_id_fkey'
            columns: ['pay_run_id']
            isOneToOne: false
            referencedRelation: 'pay_runs'
            referencedColumns: ['id']
          },
          {
            foreignKeyName: 'pay_adjustments_appointment_employee_id_fkey'
            columns: ['appointment_employee_id']
            isOneToOne: false
            referencedRelation: 'appointment_employees'
            referencedColumns: ['id']
          },
        ]
      }
    }
    Views: {
      appointment_employees_employee_view: {
        Row: {
          id: string
          appointment_id: string
          employee_id: string
          clocked_in_at: string | null
          clocked_out_at: string | null
          created_at: string
          updated_at: string
          is_archived: boolean
        }
        Relationships: []
      }
      appointments_employee_view: {
        Row: {
          id: string
          client_id: string
          job_id: string
          recurrence_series_id: string | null
          scheduled_date: string
          scheduled_start_time: string
          scheduled_end_time: string
          status: string
          notes: string | null
          created_at: string | null
          updated_at: string | null
          is_archived: boolean | null
          location_id: string | null
          manually_completed: boolean | null
        }
        Relationships: []
      }
      employees_employee_view: {
        Row: {
          id: string
          user_id: string
          full_name: string
          phone: string | null
          started_at: string | null
          is_active: boolean
          created_at: string
          updated_at: string
          is_archived: boolean
        }
        Relationships: []
      }
      invoices_with_status: {
        Row: {
          id: string
          client_id: string
          status: 'draft' | 'issued' | 'paid' | 'void'
          issued_date: string | null
          due_date: string | null
          notes: string | null
          created_at: string | null
          updated_at: string | null
          is_archived: boolean
          invoice_number: string | null
          is_automatic: boolean
          paid_date: string | null
          payment_method: string | null
          payment_reference: string | null
          total_cents: number
          effective_status: 'draft' | 'issued' | 'paid' | 'void' | 'overdue'
          activity_date: string | null
          is_mark_paid: boolean
        }
        Relationships: []
      }
      // Admin-only (20261014230000). A session on a paid run reports its claim's frozen values.
      pay_period_sessions: {
        Row: {
          employee_id: string
          period_start: string
          appointment_id: string
          appointment_employee_id: string
          scheduled_date: string
          scheduled_start_time: string
          scheduled_end_time: string
          client_name: string | null
          job_name: string | null
          appointment_status: 'scheduled' | 'in_progress' | 'completed' | 'cancelled'
          is_payable: boolean
          clocked_in_at: string | null
          clocked_out_at: string | null
          state: 'upcoming' | 'not_clocked' | 'in_progress' | 'open' | 'closed'
          is_open_shift: boolean
          is_missing_clock: boolean
          is_odd_duration: boolean
          clocked_minutes: number | null
          base_rate_cents: number | null
          pay_premium_cents: number | null
          effective_rate_cents: number | null
          amount_cents: number | null
          has_no_rate: boolean
          pay_run_id: string | null
          pay_run_kind: 'regular' | 'off_cycle' | null
          pay_run_status: 'draft' | 'finalized' | 'paid' | null
        }
        Relationships: []
      }
      pay_adjustments_employee_view: {
        Row: {
          id: string
          pay_run_id: string
          amount_cents: number
          reason: string
          linked_scheduled_date: string | null
          linked_client_name: string | null
          created_at: string
        }
        Relationships: []
      }
      pay_run_lines_employee_view: {
        Row: {
          id: string
          pay_run_id: string
          scheduled_date: string
          client_name: string
          minutes: number
          rate_cents: number
          amount_cents: number
        }
        Relationships: []
      }
      pay_runs_employee_view: {
        Row: {
          id: string
          period_start: string
          kind: string
          paid_on: string
          payout_method: string | null
          total_cents: number
          payout_parts: Json
        }
        Relationships: []
      }
      // Admin-only. payout_parts: the paid run's ordered [{ method, amount_cents }]; null until paid.
      pay_runs_with_payout_parts: {
        Row: {
          id: string
          employee_id: string
          period_start: string
          kind: 'regular' | 'off_cycle'
          status: 'draft' | 'finalized' | 'paid'
          paid_on: string | null
          payout_method: string | null
          payout_parts: Json | null
          finalized_at: string | null
        }
        Relationships: []
      }
      client_last_visits: {
        Row: {
          client_id: string
          name: string
          is_active: boolean
          is_archived: boolean
          last_visit_date: string | null
          next_visit_date: string | null
          days_quiet: number | null
        }
        Relationships: []
      }
      clients_employee_view: {
        Row: {
          id: string
          name: string
        }
        Relationships: []
      }
      jobs_employee_view: {
        Row: {
          id: string
          name: string
          description: string | null
          is_archived: boolean
        }
        Relationships: []
      }
      removed_sessions_employee_view: {
        Row: {
          id: string
          appointment_id: string
          employee_id: string
          scheduled_date: string
          client_name: string
          job_name: string
          clocked_in_at: string | null
          clocked_out_at: string | null
        }
        Relationships: []
      }
    }
    Functions: {
      acknowledge_odd_duration: {
        Args: {
          assignment_id: string
          expected_clock_in: string | null
          expected_clock_out: string | null
          note: string
        }
        Returns: undefined
      }
      cancel_appointments: {
        Args: { p_appointment_ids: string[] }
        Returns: Json
      }
      client_last_visits_on: {
        Args: { p_today: string }
        Returns: {
          client_id: string
          name: string
          is_active: boolean
          is_archived: boolean
          last_visit_date: string | null
          next_visit_date: string | null
          days_quiet: number | null
        }[]
      }
      correct_session_clocks: {
        Args: {
          assignment_id: string
          new_clock_in: string | null
          new_clock_out: string | null
          reason: string | null
        }
        Returns: undefined
      }
      delete_appointments: {
        Args: {
          p_appointment_ids: string[]
          p_series_id: string | null
          p_series_change: string
          p_end_before: string | null
        }
        Returns: Json
      }
      delete_unprotected_series_appointments: {
        Args: { appointment_ids: string[] }
        Returns: string[]
      }
      invoice_archive: {
        Args: { p_invoice_id: string }
        Returns: undefined
      }
      invoice_create_draft: {
        Args: {
          p_client_id: string
          p_appointment_ids: string[]
          p_due_date: string | null
          p_internal_note: string | null
          p_notes: string | null
        }
        Returns: string
      }
      invoice_issue: {
        Args: { p_invoice_id: string; p_lines: Json; p_due_date: string | null }
        Returns: string
      }
      invoice_receivables_totals: {
        Args: { p_client_id?: string | null }
        Returns: {
          outstanding_cents: number
          overdue_cents: number
          no_due_date_cents: number
          unpaid_count: number
          draft_count: number
        }[]
      }
      invoice_mark_paid: {
        Args: {
          p_client_id: string
          p_lines: Json
          p_paid_date: string | null
          p_method: string
          p_reference: string | null
          p_internal_note: string | null
        }
        Returns: Json
      }
      invoice_record_payment: {
        Args: { p_invoice_id: string; p_paid_date: string | null; p_method: string; p_reference: string | null }
        Returns: undefined
      }
      invoice_set_internal_note: {
        Args: { p_invoice_id: string; p_internal_note: string | null }
        Returns: undefined
      }
      invoice_unarchive: {
        Args: { p_invoice_id: string }
        Returns: undefined
      }
      invoice_undo_payment: {
        Args: { p_invoice_id: string }
        Returns: undefined
      }
      invoice_update_draft: {
        Args: {
          p_invoice_id: string
          p_add_appointment_ids: string[]
          p_remove_appointment_ids: string[]
          p_write_details: boolean
          p_due_date: string | null
          p_notes: string | null
        }
        Returns: undefined
      }
      invoice_update_payment: {
        Args: { p_invoice_id: string; p_paid_date: string | null; p_method: string; p_reference: string | null }
        Returns: undefined
      }
      invoice_void: {
        Args: { p_invoice_id: string }
        Returns: undefined
      }
      pay_period_has_ended: {
        Args: { day: string }
        Returns: boolean
      }
      pay_period_start: {
        Args: { day: string }
        Returns: string
      }
      payroll_settings: {
        Args: Record<PropertyKey, never>
        Returns: { pay_period_anchor: string; payroll_start: string }
      }
      finalize_pay_runs: {
        Args: { p_targets: Json }
        Returns: {
          employee_id: string
          period_start: string
          code: string
          message: string | null
          detail: Json | null
          pay_run_id: string | null
        }[]
      }
      finalize_pay_run_early: {
        Args: { p_employee_id: string; p_period_start: string }
        Returns: string
      }
      undo_finalize_pay_run: {
        Args: { p_run_id: string }
        Returns: undefined
      }
      add_pay_adjustment: {
        Args: {
          p_employee_id: string
          p_period_start: string
          p_amount_cents: number
          p_reason: string
          p_appointment_employee_id: string | null
        }
        Returns: string
      }
      delete_pay_adjustment: {
        Args: { p_adjustment_id: string }
        Returns: undefined
      }
      add_cleaner_to_pay_period: {
        Args: { p_employee_id: string; p_period_start: string }
        Returns: string
      }
      remove_cleaner_from_pay_period: {
        Args: { p_employee_id: string; p_period_start: string }
        Returns: undefined
      }
      start_off_cycle_run: {
        Args: { p_employee_id: string; p_period_start: string }
        Returns: string
      }
      mark_pay_runs_paid: {
        Args: { p_items: Json; p_paid_on: string }
        Returns: {
          pay_run_id: string
          code: string
          message: string | null
          detail: Json | null
        }[]
      }
      update_pay_run_payout: {
        Args: { p_run_id: string; p_payout_method: string | null; p_paid_on: string; p_parts?: Json | null }
        Returns: undefined
      }
      // Split payout (20261123100000): p_parts is [{ method, amount_cents }], two or more.
      mark_pay_run_paid_with_parts: {
        Args: { p_run_id: string; p_parts: Json; p_paid_on: string }
        Returns: undefined
      }
    }
  }
}

export type Tables<T extends keyof Database['public']['Tables']> = Database['public']['Tables'][T]['Row']
export type TablesInsert<T extends keyof Database['public']['Tables']> = Database['public']['Tables'][T]['Insert']
export type TablesUpdate<T extends keyof Database['public']['Tables']> = Database['public']['Tables'][T]['Update']
export type Views<T extends keyof Database['public']['Views']> = Database['public']['Views'][T]['Row']