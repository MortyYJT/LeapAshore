// The short names Chinese applicants use for schools, printed on an application's line bullet.
//
// Source: the names come from the catalogue (`api/data/requirements/_schools.json` and each requirement
// file's `school_name_en`); the short names are the ones in common use among Chinese applicants, chosen
// by Claude and awaiting MortyYJT's review (`note/decisions.md`, 2026-12-02). A school is listed only
// when its short name is clearly in wide use; any other school falls back to `lineCode`'s rule. A Latin
// code is used only where that is what applicants say (UCL, KCL, LSE). Codes are at most four Chinese
// characters or five Latin capitals, so they fit a bullet.
//
// Each entry is one catalogue school: its code, then every name the catalogue gives it, written exactly
// as the catalogue writes it (Hong Kong and Macau schools in traditional characters). Lookups go through
// `normaliseSchoolName`, so simplified spellings, letter case and a leading "The" need no extra key.

export type SchoolAbbreviation = readonly [code: string, names: readonly string[]];

export const SCHOOL_ABBREVIATIONS: readonly SchoolAbbreviation[] = [
  // Australia
  ["新南", ["新南威尔士大学", "The University of New South Wales (UNSW Sydney)"]],
  ["墨大", ["墨尔本大学", "The University of Melbourne"]],
  ["悉大", ["悉尼大学", "The University of Sydney"]],
  ["澳国立", ["澳大利亚国立大学", "Australian National University (ANU)"]],
  ["莫纳什", ["莫纳什大学", "Monash University"]],
  ["昆大", ["昆士兰大学", "The University of Queensland"]],
  ["西澳", ["西澳大学", "The University of Western Australia"]],
  ["阿大", ["阿德莱德大学", "Adelaide University"]],
  ["UTS", ["悉尼科技大学", "The University of Technology Sydney (UTS)"]],
  ["RMIT", ["皇家墨尔本理工大学", "RMIT University"]],
  ["QUT", ["昆士兰科技大学", "Queensland University of Technology (QUT)"]],
  // Hong Kong and Macau
  ["港大", ["香港大學", "The University of Hong Kong"]],
  ["港中文", ["香港中文大學", "The Chinese University of Hong Kong (CUHK)"]],
  ["港科大", ["香港科技大學", "The Hong Kong University of Science and Technology"]],
  ["港理工", ["香港理工大學", "The Hong Kong Polytechnic University"]],
  ["港城大", ["香港城市大學", "City University of Hong Kong (CityUHK)"]],
  ["港浸会", ["香港浸會大學", "Hong Kong Baptist University"]],
  ["港教大", ["香港教育大學", "The Education University of Hong Kong"]],
  ["澳大", ["澳門大學", "University of Macau"]],
  ["澳科大", ["澳門科技大學", "Macau University of Science and Technology"]],
  ["澳城大", ["澳門城市大學", "City University of Macau"]],
  // Singapore and Malaysia
  ["新国立", ["新加坡国立大学", "National University of Singapore (NUS)"]],
  ["南洋理工", ["南洋理工大学", "Nanyang Technological University, Singapore (NTU Singapore)"]],
  ["马大", ["马来亚大学", "Universiti Malaya (UM)"]],
  // United Kingdom and Ireland
  ["帝国理工", ["帝国理工学院", "Imperial College London"]],
  ["牛津", ["牛津大学", "University of Oxford"]],
  ["剑桥", ["剑桥大学", "University of Cambridge"]],
  ["UCL", ["伦敦大学学院", "UCL", "University College London (UCL)"]],
  ["爱大", ["爱丁堡大学", "The University of Edinburgh"]],
  ["KCL", ["伦敦国王学院", "King's College London"]],
  ["曼大", ["曼彻斯特大学", "The University of Manchester"]],
  ["布大", ["布里斯托大学", "University of Bristol"]],
  ["LSE", ["伦敦政治经济学院", "The London School of Economics and Political Science (LSE)"]],
  ["华威", ["华威大学", "University of Warwick"]],
  ["伯明翰", ["伯明翰大学", "University of Birmingham"]],
  ["利兹", ["利兹大学", "University of Leeds"]],
  ["格大", ["格拉斯哥大学", "University of Glasgow"]],
  ["谢菲", ["谢菲尔德大学", "The University of Sheffield"]],
  ["杜伦", ["杜伦大学", "Durham University"]],
  ["诺丁汉", ["诺丁汉大学", "University of Nottingham"]],
  ["玛丽女王", ["伦敦玛丽女王大学", "Queen Mary University of London"]],
  ["南安", ["南安普顿大学", "University of Southampton"]],
  ["圣安", ["圣安德鲁斯大学", "University of St Andrews"]],
  ["巴斯", ["巴斯大学", "University of Bath"]],
  ["埃克塞特", ["埃克塞特大学", "University of Exeter"]],
  ["利物浦", ["利物浦大学", "University of Liverpool"]],
  ["纽卡", ["纽卡斯尔大学（英国）", "Newcastle University"]],
  ["约克", ["约克大学（英国）", "University of York"]],
  ["兰卡", ["兰卡斯特大学", "Lancaster University"]],
  ["卡迪夫", ["卡迪夫大学", "Cardiff University"]],
  ["拉夫堡", ["拉夫堡大学", "Loughborough University"]],
  ["圣三一", ["都柏林圣三一大学", "Trinity College Dublin, The University of Dublin"]],
  // United States
  ["麻省理工", ["麻省理工学院", "Massachusetts Institute of Technology (MIT)"]],
  ["斯坦福", ["斯坦福大学", "Stanford University"]],
  ["哈佛", ["哈佛大学", "Harvard University"]],
  ["加州理工", ["加州理工学院", "California Institute of Technology (Caltech)"]],
  ["宾大", ["宾夕法尼亚大学", "University of Pennsylvania"]],
  ["康奈尔", ["康奈尔大学", "Cornell University"]],
  ["耶鲁", ["耶鲁大学", "Yale University"]],
  ["JHU", ["约翰斯·霍普金斯大学", "Johns Hopkins University"]],
  ["伯克利", ["加州大学伯克利分校", "University of California, Berkeley (UCB)"]],
  ["芝大", ["芝加哥大学", "University of Chicago"]],
  ["普林斯顿", ["普林斯顿大学", "Princeton University"]],
  ["哥大", ["哥伦比亚大学", "Columbia University"]],
  ["UCLA", ["加州大学洛杉矶分校", "University of California, Los Angeles (UCLA)"]],
  ["密大", ["密歇根大学安娜堡分校", "University of Michigan-Ann Arbor"]],
  ["CMU", ["卡内基梅隆大学", "Carnegie Mellon University"]],
  ["NYU", ["纽约大学", "New York University (NYU)"]],
  ["布朗", ["布朗大学", "Brown University"]],
  ["杜克", ["杜克大学", "Duke University"]],
  ["UIUC", ["伊利诺伊大学厄巴纳-香槟分校", "University of Illinois Urbana-Champaign"]],
  ["UCSD", ["加州大学圣地亚哥分校", "University of California, San Diego (UCSD)"]],
  ["宾州州立", ["宾夕法尼亚州立大学", "Pennsylvania State University"]],
  ["BU", ["波士顿大学", "Boston University"]],
  ["普渡", ["普渡大学", "Purdue University"]],
  ["莱斯", ["莱斯大学", "Rice University"]],
  ["UCD", ["加州大学戴维斯分校", "University of California, Davis"]],
  ["USC", ["南加州大学", "University of Southern California"]],
  ["UNC", ["北卡罗来纳大学教堂山分校", "University of North Carolina at Chapel Hill"]],
  ["TAMU", ["得克萨斯农工大学", "Texas A&M University"]],
  ["ASU", ["亚利桑那州立大学", "Arizona State University"]],
  ["UCSB", ["加州大学圣塔芭芭拉分校", "University of California, Santa Barbara (UCSB)"]],
  ["密州立", ["密歇根州立大学", "Michigan State University"]],
  ["UCI", ["加州大学尔湾分校", "University of California, Irvine"]],
  ["UMD", ["马里兰大学帕克分校", "University of Maryland, College Park"]],
  ["明大", ["明尼苏达大学", "University of Minnesota (System)"]],
  ["UVA", ["弗吉尼亚大学", "University of Virginia"]],
  ["达特茅斯", ["达特茅斯学院", "Dartmouth College"]],
  ["匹大", ["匹兹堡大学", "University of Pittsburgh"]],
  // Canada
  ["多大", ["多伦多大学", "University of Toronto"]],
  ["UBC", ["不列颠哥伦比亚大学", "University of British Columbia"]],
  ["麦吉尔", ["麦吉尔大学", "McGill University"]],
  ["滑铁卢", ["滑铁卢大学", "University of Waterloo"]],
  ["麦马", ["麦克马斯特大学", "McMaster University"]],
  ["西安大略", ["西安大略大学", "Western University"]],
  // Europe
  ["ETH", ["苏黎世联邦理工学院", "ETH Zurich"]],
  ["EPFL", ["洛桑联邦理工学院", "EPFL – École polytechnique fédérale de Lausanne"]],
  ["慕工大", ["慕尼黑工业大学", "Technical University of Munich"]],
  ["代尔夫特", ["代尔夫特理工大学", "Delft University of Technology"]],
  ["KTH", ["瑞典皇家理工学院", "KTH Royal Institute of Technology"]],
  ["亚琛工大", ["亚琛工业大学", "RWTH Aachen University"]],
  ["DTU", ["丹麦技术大学", "Technical University of Denmark"]],
  ["KIT", ["卡尔斯鲁厄理工学院", "KIT, Karlsruhe Institute of Technology", "Karlsruhe Institute of Technology (KIT)"]],
  ["柏林工大", ["柏林工业大学", "Technische Universität Berlin (TU Berlin)"]],
  ["米理", ["米兰理工大学", "Politecnico di Milano"]],
  ["都灵理工", ["都灵理工大学", "Politecnico di Torino"]],
  // South Korea
  ["KAIST", ["韩国科学技术院", "KAIST"]],
];

/**
 * The traditional characters in the catalogue's Hong Kong and Macau names, mapped to their simplified
 * forms, so 香港大學 and 香港大学 are the same key. Not a general converter.
 */
const SIMPLIFIED: Readonly<Record<string, string>> = {
  學: "学", 會: "会", 門: "门", 專: "专", 藝: "艺", 樹: "树", 嶺: "岭", 聖: "圣", 濟: "济", 職: "职",
  業: "业", 訓: "训", 練: "练", 東: "东", 華: "华", 倫: "伦", 貢: "贡", 創: "创", 隊: "队", 遊: "游",
  鏡: "镜", 護: "护",
};

/**
 * The form a school name is looked up by: Unicode-compatible (full-width brackets become ASCII),
 * traditional characters simplified, Latin letters lower-cased, curly apostrophes straight, a leading
 * "The" and a trailing bracketed English tag such as "(NUS)" dropped, and runs of spaces collapsed. A
 * bracket holding Chinese stays, because it tells two schools of the same name apart (纽卡斯尔大学（英国）).
 */
export function normaliseSchoolName(name: string): string {
  return Array.from(name.normalize("NFKC"), (c) => SIMPLIFIED[c] ?? c)
    .join("")
    .toLocaleLowerCase("en")
    .replace(/[‘’]/g, "'")
    .replace(/\s+/g, " ")
    .trim()
    .replace(/\s*\([^()㐀-鿿]*\)$/u, "")
    .replace(/^the /, "")
    .trim();
}

const BY_NAME = new Map<string, string>(
  SCHOOL_ABBREVIATIONS.flatMap(([code, names]) => names.map((name) => [normaliseSchoolName(name), code] as const)),
);

/** The listed short name for a school, or null when the school is not listed. */
export function schoolAbbreviation(school: string): string | null {
  const key = normaliseSchoolName(school);
  return key ? (BY_NAME.get(key) ?? null) : null;
}
