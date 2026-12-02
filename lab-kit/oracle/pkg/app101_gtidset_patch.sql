set define off
set sqlblanklines on
set serveroutput on
whenever sqlerror exit failure rollback
whenever oserror exit failure rollback
alter session set container=ORCLPDB1;

declare
  l_apex number;
begin
  select count(*) into l_apex from dba_registry
   where comp_id = 'APEX' and status = 'VALID' and schema = 'APEX_260100';
  if l_apex != 1 then
    raise_application_error(-20004, 'A valid APEX 26.1 installation is required in ORCLPDB1.');
  end if;
end;
/

declare
  l_workspace number;
  l_page_template number;
  l_region_template number;
  l_parent number;
  l_existing_page number;
  l_existing_menu number;
  l_columns varchar2(32767);
  l_values varchar2(32767);
  l_id number;
  l_text varchar2(128) := unistr('MySQL \2192 HeatWave (GTIDSET)');
  l_link varchar2(128) := 'f?p=&APP_ID.:195:&SESSION.::&DEBUG.:::';
  l_static_id varchar2(128) := 'mysql-heatwave-gtidset';
begin
  select workspace_id into l_workspace
    from apex_workspaces where workspace = 'OGG';
  apex_util.set_security_group_id(l_workspace);

  select count(*) into l_existing_page
    from apex_applications
   where application_id = 101 and workspace = 'OGG' and upper(alias) = 'GOLDENGATE-CONSOLE';
  if l_existing_page != 1 then
    raise_application_error(-20001, 'Install App 101 in workspace OGG before applying the GTIDSET patch.');
  end if;

  select id into l_parent from apex_260100.wwv_flow_list_items
   where flow_id = 101 and static_id = 'migration-initial-load';

  select count(*) into l_existing_page from apex_260100.wwv_flow_steps
   where flow_id = 101 and (id = 195 or upper(alias) = 'MYSQL-HEATWAVE-GTIDSET');
  select count(*) into l_existing_menu from apex_260100.wwv_flow_list_items
   where flow_id = 101 and static_id = l_static_id;
  if l_existing_page != 0 or l_existing_menu != 0 then
    if l_existing_page = 1 and l_existing_menu = 1 then
      select count(*) into l_existing_page from apex_260100.wwv_flow_steps
       where flow_id = 101 and id = 195 and upper(alias) = 'MYSQL-HEATWAVE-GTIDSET';
      select count(*) into l_existing_menu from apex_260100.wwv_flow_list_items
       where flow_id = 101 and static_id = l_static_id
         and parent_list_item_id = l_parent and list_item_link_target = l_link;
      if l_existing_page = 1 and l_existing_menu = 1 then
        dbms_output.put_line('SKIP: GTIDSET page and menu already exist.');
        return;
      end if;
    end if;
    raise_application_error(-20002, 'Page 195, its alias, or its menu is occupied. No components were changed.');
  end if;

  select step_template into l_page_template
    from apex_260100.wwv_flow_steps where flow_id = 101 and id = 194;
  select plug_template into l_region_template
    from apex_260100.wwv_flow_page_plugs
   where flow_id = 101 and page_id = 194 and static_id = 'mysql-heatwave-migration-content';

  apex_application_install.set_workspace_id(l_workspace);
  apex_application_install.set_application_id(101);
  apex_application_install.set_schema('GGADMIN');
  wwv_flow_imp.import_begin(
    p_version_yyyy_mm_dd => '2026.03.30', p_release => '26.1.0',
    p_default_workspace_id => l_workspace, p_default_application_id => 101,
    p_default_id_offset => 0, p_default_owner => 'GGADMIN');

wwv_flow_imp_page.create_page(
 p_id=>195
,p_name=>unistr('MySQL \2192 HeatWave (GTIDSET)')
,p_alias=>'MYSQL-HEATWAVE-GTIDSET'
,p_step_title=>'MySQL to HeatWave (GTIDSET)'
,p_autocomplete_on_off=>'OFF'
,p_step_template=>l_page_template
,p_page_template_options=>'#DEFAULT#'
,p_protection_level=>'C'
,p_builder_icon_css_class=>'fa-exchange'
,p_page_component_map=>'10'
);
wwv_flow_imp_page.create_page_plug(
 p_id=>apex_260100.wwv_flow_id.next_val
,p_plug_name=>'MySQL to HeatWave (GTIDSET)'
,p_static_id=>'mysql-heatwave-gtidset-content'
,p_region_template_options=>'#DEFAULT#'
,p_plug_template=>l_region_template
,p_plug_display_sequence=>10
,p_plug_source_type=>'NATIVE_PLSQL'
,p_plug_source=>q'~begin
sys.htp.prn(q'!<section id="mh-gtid">
<style>
section#mh-gtid {max-width:72rem;margin:auto;}
section#mh-gtid fieldset {margin:0 0 1.1rem;padding:1rem;border:1px solid #cbd5e1;border-radius:4px;}
section#mh-gtid legend {font-weight:700;padding:0 .4rem;}
section#mh-gtid label {display:block;margin:.6rem 0;}
section#mh-gtid input:not([type=checkbox]), section#mh-gtid textarea {display:block;width:100%;max-width:100%;margin:.25rem 0;}
section#mh-gtid textarea {min-height:7rem;font-family:monospace;}
section#mh-gtid .mh-gtid-grid {display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,18rem),1fr));gap:1rem;}
</style>
<fieldset><legend>1. Dump boundary</legend>
<label>MySQL Shell dump manifest (@.json)
<input id="mhg-file" type="file" accept=".json,application/json"></label>
<p id="mhg-status" role="status" aria-live="polite"></p>
<label>GTID set<textarea id="mhg-gtids" readonly rows="4"></textarea></label>
<div class="mh-gtid-grid">
<label>Dump server or Clone<input id="mhg-donor" maxlength="128" autocomplete="off"></label>
<label>Production Source for Extract<input id="mhg-source" maxlength="128" autocomplete="off"></label>
</div>
<label><input id="mhg-boundary" type="checkbox"> I verified the dump completed, its boundary matches the production Source, and the required binlogs are available.</label>
</fieldset>
<fieldset id="mhg-extract" disabled><legend>2. Extract</legend>
<p>Lab profile: src_mysql / game to trg_mysql / game_hw. Reserve new groups MX02, MR02 and trail m2 for this migration. The Source entered above is a review label. Verify that src_mysql connects to it.</p>
<button class="t-Button" type="button" id="mhg-build">Generate Extract commands</button>
<label>MX02 parameters<textarea id="mhg-extract-params" readonly rows="5"></textarea></label>
<label>Source Admin Client<textarea id="mhg-extract-cmd" readonly rows="6"></textarea></label>
</fieldset>
<fieldset id="mhg-replicat" disabled><legend>3. Replicat</legend>
<label><input id="mhg-loaded" type="checkbox"> HeatWave initial load is verified and MX02 is writing post-dump changes to the new m2 trail.</label>
<label>MR02 parameters<textarea id="mhg-replicat-params" readonly rows="4"></textarea></label>
<label>Target Admin Client (existing game_hw.gg_checkpoint)<textarea id="mhg-replicat-cmd" readonly rows="5"></textarea></label>
</fieldset>
</section>
<script>
(function () {
  "use strict";
  const el = id => document.getElementById("mhg-" + id);
  const file = el("file"), gtidField = el("gtids"), status = el("status");
  const donor = el("donor"), source = el("source"), boundary = el("boundary");
  const extract = el("extract"), replicat = el("replicat"), loaded = el("loaded");
  let gtid = "", fileRequest = 0;
  function clearReplicat() {
    loaded.checked = false;
    replicat.disabled = true;
    el("replicat-params").value = el("replicat-cmd").value = "";
  }
  function resetPlan() {
    extract.disabled = !(gtid && donor.value.trim() && source.value.trim() && boundary.checked);
    el("extract-params").value = el("extract-cmd").value = "";
    clearReplicat();
  }
  file.addEventListener("change", async function () {
    const request = ++fileRequest;
    gtid = gtidField.value = "";
    boundary.checked = false;
    resetPlan();
    status.textContent = "";
    const selected = file.files[0];
    if (!selected) return;
    try {
      if (selected.size > 2 * 1024 * 1024) throw new Error("The dump manifest exceeds 2 MiB.");
      const data = JSON.parse(await selected.text());
      if (request !== fileRequest) return;
      if (!data || data.consistent !== true || data.gtidExecutedInconsistent !== false) {
        throw new Error("The manifest must confirm a consistent snapshot and GTID set.");
      }
      const uuid = "[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}";
      const interval = "[1-9][0-9]*(?:-[1-9][0-9]*)?";
      const group = uuid + "(?::" + interval + ")+";
      const format = new RegExp("^" + group + "(?:," + group + ")*$", "i");
      const value = typeof data.gtidExecuted === "string"
        ? data.gtidExecuted.trim().replace(/,[\t\r\n ]*/g, ",") : "";
      if (value.length > 65536 || !format.test(value)) {
        throw new Error("Expected an untagged MySQL GTID set of at most 64 KiB.");
      }
      gtid = gtidField.value = value;
      status.textContent = "GTID set read from @.json.";
    } catch (error) {
      if (request === fileRequest) status.textContent = error.message;
    }
    if (request === fileRequest) resetPlan();
  });
  [donor, source].forEach(input => input.addEventListener("input", function () {
    boundary.checked = false;
    resetPlan();
  }));
  boundary.addEventListener("change", resetPlan);
  el("build").addEventListener("click", function () {
    if (extract.disabled) return;
    el("extract-params").value = [
      "EXTRACT MX02", "USERIDALIAS src_mysql DOMAIN OracleGoldenGate",
      'SETENV (TZ="UTC")', "EXTTRAIL m2",
      "TABLE game.player_account;", "TABLE game.purchase_order;"
    ].join("\n");
    el("extract-cmd").value = [
      "DBLOGIN USERIDALIAS src_mysql DOMAIN OracleGoldenGate",
      'ADD EXTRACT MX02, TRANLOG, GTIDSET "' + gtid + '"',
      "ADD EXTTRAIL m2, EXTRACT MX02, MEGABYTES 50",
      "START EXTRACT MX02", "INFO EXTRACT MX02, SHOWCH"
    ].join("\n");
    replicat.disabled = false;
  });
  loaded.addEventListener("change", function () {
    el("replicat-params").value = loaded.checked ? [
      "REPLICAT MR02", "USERIDALIAS trg_mysql DOMAIN OracleGoldenGate",
      "MAP game.player_account, TARGET game_hw.player_account;",
      "MAP game.purchase_order, TARGET game_hw.purchase_order;"
    ].join("\n") : "";
    el("replicat-cmd").value = loaded.checked ? [
      "DBLOGIN USERIDALIAS trg_mysql DOMAIN OracleGoldenGate",
      "ADD REPLICAT MR02, EXTTRAIL m2, CHECKPOINTTABLE game_hw.gg_checkpoint",
      "START REPLICAT MR02", "INFO REPLICAT MR02, SHOWCH"
    ].join("\n") : "";
  });
  resetPlan();
}());
</script>!'); end;~'
);
  -- Reuse the neighboring item's list, parent and authorization settings.
  l_id := apex_260100.wwv_flow_id.next_val;
  for col in (
    select column_name from all_tab_cols
     where owner = 'APEX_260100' and table_name = 'WWV_FLOW_LIST_ITEMS'
       and virtual_column = 'NO' and hidden_column = 'NO'
     order by column_id
  ) loop
    l_columns := l_columns || ',' || col.column_name;
    l_values := l_values || ',' || case col.column_name
      when 'ID' then ':new_id'
      when 'STATIC_ID' then ':static_id'
      when 'LIST_ITEM_LINK_TEXT' then ':link_text'
      when 'LIST_ITEM_LINK_TARGET' then ':link_target'
      when 'LIST_ITEM_DISPLAY_SEQUENCE' then '20'
      when 'LIST_ITEM_CURRENT_FOR_PAGES' then '''195'''
      else col.column_name end;
  end loop;

  -- Bind by name because column order comes from the APEX 26.1 dictionary.
  declare
    c integer := dbms_sql.open_cursor;
    n integer;
  begin
    dbms_sql.parse(c,
      'insert into apex_260100.wwv_flow_list_items (' || substr(l_columns,2) ||
      ') select ' || substr(l_values,2) ||
      ' from apex_260100.wwv_flow_list_items where flow_id=101' ||
      ' and static_id=''mysql-heatwave-migration'' and parent_list_item_id=:parent', dbms_sql.native);
    dbms_sql.bind_variable(c, ':new_id', l_id);
    dbms_sql.bind_variable(c, ':static_id', l_static_id);
    dbms_sql.bind_variable(c, ':link_text', l_text);
    dbms_sql.bind_variable(c, ':link_target', l_link);
    dbms_sql.bind_variable(c, ':parent', l_parent);
    n := dbms_sql.execute(c);
    dbms_sql.close_cursor(c);
    if n != 1 then
      raise_application_error(-20003, 'Expected one existing MySQL to HeatWave menu item.');
    end if;
  exception
    when others then
      if dbms_sql.is_open(c) then dbms_sql.close_cursor(c); end if;
      raise;
  end;
  wwv_flow_imp.import_end(p_auto_install_sup_obj => false);
  commit;
  dbms_output.put_line('OK: App 101 GTIDSET page and submenu added.');
end;
/
exit success
