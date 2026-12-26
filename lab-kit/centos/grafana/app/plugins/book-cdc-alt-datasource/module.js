System.register(['@grafana/data', '@grafana/runtime', 'rxjs'], function (exports) {
  let api, runtime, Observable, serial = 0;
  function installPieDepth() {
    if (document.getElementById('book-cdc-pie-depth')) return;
    // Keep Grafana's native arcs, hover targets, and labels; add depth only to the paint.
    const style = document.createElement('style');
    style.id = 'book-cdc-pie-depth';
    style.textContent = `
      @media (forced-colors: none) {
        :is([data-testid="data-testid Panel header 업무 유형별 거래 금액"],
            [data-testid="data-testid Panel header 업무 유형별 거래 건수"],
            [data-testid="data-testid Panel header 펀드별 거래 좌수 (FUND_CNT)"])
          svg:has(> g > defs > radialGradient[id^="PieChart"]) {
          transform: scaleY(.93);
        }
        :is([data-testid="data-testid Panel header 업무 유형별 거래 금액"],
            [data-testid="data-testid Panel header 업무 유형별 거래 건수"],
            [data-testid="data-testid Panel header 펀드별 거래 좌수 (FUND_CNT)"])
          svg:has(> g > defs > radialGradient[id^="PieChart"]) > g > g:has(> path) {
          filter: url(#book-cdc-arc-extrusion);
        }
      }`;
    document.head.append(style);
    document.body.insertAdjacentHTML('beforeend', `
      <svg width="0" height="0" aria-hidden="true" style="position:absolute" xmlns="http://www.w3.org/2000/svg">
        <defs><filter id="book-cdc-arc-extrusion" x="-20%" y="-20%" width="140%" height="150%" color-interpolation-filters="sRGB">
          <feOffset in="SourceGraphic" dy="7" result="side"/>
          <feComponentTransfer in="side" result="shade">
            <feFuncR type="linear" slope=".50"/><feFuncG type="linear" slope=".53"/><feFuncB type="linear" slope=".60"/>
          </feComponentTransfer>
          <feMerge><feMergeNode in="shade"/><feMergeNode in="SourceGraphic"/></feMerge>
        </filter></defs>
      </svg>`);
  }
  function frame(snapshot, target) {
    const field = (name, type, values) => ({name, type, values});
    const value = snapshot[target.key];
    let fields;
    if (target.shape === 'pie') {
      fields = Object.entries(value || {}).map(([key, n]) => field(key, 'number', [n]));
      if (!fields.length) fields = [field('해약', 'number', [null])];
    } else if (target.columns) {
      const rows = value || [];
      fields = target.columns.map(([key, type, name]) => field(name || key, type, rows.map(row => row[key])));
    } else {
      fields = [field('value', target.shape || 'number', [value ?? null])];
    }
    return api.toDataFrame({name: target.key, refId: target.refId, fields});
  }
  return {
    setters: [(m) => {api=m;}, (m) => {runtime=m;}, (m) => {Observable=m.Observable;}],
    execute() {
      installPieDepth();
      class BookAlt extends api.DataSourceApi {
        constructor(settings) {
          super(settings);
        }
        query(request) {
          return new Observable(observer => {
            const targets = request.targets.filter(target => !target.hide);
            if (!targets.length) { observer.next({data: [], state: 'Done'}); observer.complete(); return; }
            const sub = runtime.getGrafanaLiveSrv().getDataStream({
              addr: {scope:'stream', namespace:'book-cdc-alt', path:'snapshot'},
              key: 'book-cdc-alt-' + (++serial),
            }).subscribe({
              next(message) {
                try {
                  for (const f of message.data || []) {
                    const field = f.fields.find(item => item.name === 'snapshot');
                    if (!field?.values.length) continue;
                    const i = field.values.length - 1;
                    const json = field.values.get ? field.values.get(i) : field.values[i];
                    const snapshot = JSON.parse(json);
                    observer.next({data: targets.map(t => frame(snapshot, t)), state:'Streaming'});
                  }
                } catch (e) { observer.error(e); }
              },
              error: error => observer.error(error),
            });
            return () => sub.unsubscribe();
          });
        }
        testDatasource() { return Promise.resolve({status:'success', message:'GoldenGate CDC stream'}); }
      }
      exports('plugin', new api.DataSourcePlugin(BookAlt));
    },
  };
});
