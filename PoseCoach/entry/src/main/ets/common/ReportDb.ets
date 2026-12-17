import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export interface ReportRecord {
  id: number;
  createdAt: number;
  sport: string;
  action: string;
  videoName: string;
  score: number;
  summary: string;
  reportJson: string;
}

const DDL = `CREATE TABLE IF NOT EXISTS reports (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  created_at INTEGER NOT NULL,
  sport TEXT NOT NULL,
  action TEXT NOT NULL,
  video_name TEXT NOT NULL,
  score INTEGER NOT NULL,
  summary TEXT NOT NULL,
  report_json TEXT NOT NULL
)`;

export class ReportDb {
  private static store: relationalStore.RdbStore | null = null;

  static async init(context: common.Context): Promise<void> {
    if (ReportDb.store) {
      return;
    }
    const config: relationalStore.StoreConfig = { name: 'pose_coach.db', securityLevel: relationalStore.SecurityLevel.S1 };
    ReportDb.store = await relationalStore.getRdbStore(context, config);
    await ReportDb.store.executeSql(DDL);
  }

  static async insert(sport: string, action: string, videoName: string, score: number, summary: string,
    reportJson: string): Promise<number> {
    const store = ReportDb.store;
    if (!store) {
      return -1;
    }
    const bucket: relationalStore.ValuesBucket = {
      'created_at': Date.now(),
      'sport': sport,
      'action': action,
      'video_name': videoName,
      'score': score,
      'summary': summary,
      'report_json': reportJson
    };
    return await store.insert('reports', bucket);
  }

  static async list(): Promise<ReportRecord[]> {
    const store = ReportDb.store;
    if (!store) {
      return [];
    }
    const predicates = new relationalStore.RdbPredicates('reports');
    predicates.orderByDesc('created_at');
    const result = await store.query(predicates);
    const records: ReportRecord[] = [];
    while (result.goToNextRow()) {
      records.push({
        id: result.getLong(result.getColumnIndex('id')),
        createdAt: result.getLong(result.getColumnIndex('created_at')),
        sport: result.getString(result.getColumnIndex('sport')),
        action: result.getString(result.getColumnIndex('action')),
        videoName: result.getString(result.getColumnIndex('video_name')),
        score: result.getLong(result.getColumnIndex('score')),
        summary: result.getString(result.getColumnIndex('summary')),
        reportJson: result.getString(result.getColumnIndex('report_json'))
      });
    }
    result.close();
    return records;
  }

  static async remove(id: number): Promise<void> {
    const store = ReportDb.store;
    if (!store) {
      return;
    }
    const predicates = new relationalStore.RdbPredicates('reports');
    predicates.equalTo('id', id);
    await store.delete(predicates);
  }
}
