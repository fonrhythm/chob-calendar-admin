export const imageIssueState=row=>!row.content_exists?'deleted':!row.still_referenced?'replaced':row.status==='healthy'?'healthy':'failed';
export const imageIssueReason=row=>({image_origin_http_error:'图片源站返回错误',image_origin_not_image:'地址返回的不是有效图片',image_too_large:'图片超过当前传输大小限制',image_origin_unavailable:'图片源站暂时无法连接',image_source_not_allowed:'图片来源未被允许',image_gateway_http_error:'图片中转请求失败，具体源站原因待复检',healthy:'最近复检通过'})[row.error_code]||'图片请求失败，原因待复检';
export const imageEditTarget=row=>row.content_exists?{path:row.content_kind==='drama'?'/drama':'/events',query:{edit:row.content_id}}:null;
